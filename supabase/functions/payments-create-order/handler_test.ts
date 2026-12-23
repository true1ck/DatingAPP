import { assertEquals, assertRejects } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import type { Razorpay } from "../_shared/razorpay.ts";
import { handleCreateOrder, type OrderDeps, type Started } from "./handler.ts";

const dateId = "11111111-1111-4111-8111-111111111111";

const started: Started = {
  payment_id: "22222222-2222-4222-8222-222222222222",
  order_id: null,
  amount_paise: 39900,
  pay_by: "2027-01-01T10:00:00+00:00",
  date_id: dateId,
  description: "Date pass, Saturday 8 PM",
  contact: "+919800000000",
  email: null,
};

const ask = (body: unknown = { date_id: dateId }) =>
  new Request("http://local", { method: "POST", body: JSON.stringify(body) });

function deps(over: Partial<OrderDeps> = {}, order: Partial<Started> = {}) {
  const calls: string[] = [];
  const api = {
    createOrder: ({ amountPaise, receipt }: { amountPaise: number; receipt: string }) => {
      calls.push(`order ${amountPaise} ${receipt}`);
      return Promise.resolve({ id: "order_new" });
    },
  } as unknown as Razorpay;
  const d: OrderDeps = {
    userId: "me",
    keyId: "rzp_test_key",
    razorpay: api,
    reportKeys: (present) => {
      calls.push(`keys ${present}`);
      return Promise.resolve();
    },
    start: (user, id) => {
      calls.push(`start ${user} ${id}`);
      return Promise.resolve({ ...started, ...order });
    },
    recordOrder: (payment, id) => {
      calls.push(`record ${payment} ${id}`);
      return Promise.resolve(id);
    },
    ...over,
  };
  return { d, calls };
}

Deno.test("makes the row first, then one order for it, and returns what checkout needs", async () => {
  const { d, calls } = deps();
  const response = await handleCreateOrder(ask(), d);
  assertEquals(await response.json(), {
    payment_id: started.payment_id,
    order_id: "order_new",
    amount_paise: 39900,
    currency: "INR",
    key_id: "rzp_test_key",
    name: "Mila",
    description: "Date pass, Saturday 8 PM",
    prefill: { contact: "+919800000000" },
    pay_by: started.pay_by,
  });
  assertEquals(calls, [
    `start me ${dateId}`,
    `order 39900 ${started.payment_id}`,
    `record ${started.payment_id} order_new`,
  ]);
});

Deno.test("an open order is returned as it is", async () => {
  const { d, calls } = deps({}, { order_id: "order_old", email: "a@example.test" });
  const body = await (await handleCreateOrder(ask(), d)).json();
  assertEquals([body.order_id, body.prefill.email], ["order_old", "a@example.test"]);
  assertEquals(calls.length, 1);
});

Deno.test("without keys nothing is created, and the database hears of it", async () => {
  const { d, calls } = deps({ razorpay: undefined, keyId: undefined });
  const error = await assertRejects(() => handleCreateOrder(ask(), d), AppError);
  assertEquals([error.code, error.status], ["payments_unavailable", 503]);
  assertEquals(calls, ["keys false"]);
});

Deno.test("a vendor that does not answer is 503 and can be tried again", async () => {
  const { d, calls } = deps({
    razorpay: { createOrder: () => Promise.reject(new Error("timeout")) } as unknown as Razorpay,
  });
  const error = await assertRejects(() => handleCreateOrder(ask(), d), AppError);
  assertEquals([error.code, error.status, error.retryable], ["payments_unavailable", 503, true]);
  assertEquals(calls.filter((c) => c.startsWith("record")), []);
});

Deno.test("the database's refusals keep their codes", async () => {
  for (
    const [code, status] of [["not_payer", 403], ["hold_expired", 400], ["already_paid", 400], [
      "payments_unavailable",
      503,
    ]] as const
  ) {
    const { d } = deps({ start: () => Promise.reject(new AppError(code, "why")) });
    const error = await assertRejects(() => handleCreateOrder(ask(), d), AppError);
    assertEquals([error.code, error.status], [code, status]);
  }
});

Deno.test("a date id is required", async () => {
  const { d, calls } = deps();
  for (const body of [{}, { date_id: "1" }, { date_id: 5 }]) {
    await assertRejects(() => handleCreateOrder(ask(body), d), AppError, "date_id");
  }
  assertEquals(calls, []);
});
