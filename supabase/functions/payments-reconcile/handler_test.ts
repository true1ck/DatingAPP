import { assertEquals } from "@std/assert";
import type { Entity, Razorpay } from "../_shared/razorpay.ts";
import { handleReconcile, type ReconcileDeps } from "./handler.ts";

function setUp(payments: { payment_id: string; order_id: string | null }[]) {
  const calls: string[] = [];
  const orders: Record<string, Entity[]> = {
    order_paid: [
      { id: "pay_failed", status: "failed" },
      { id: "pay_ok", status: "captured" },
    ],
    order_refunded: [{ id: "pay_back", status: "refunded", amount_refunded: 39900 }],
    order_found: [{ id: "pay_late", status: "captured" }],
  };
  const api = {
    ordersByReceipt: (receipt: string) =>
      Promise.resolve(receipt === "orphan" ? [{ id: "order_found" }] : []),
    orderPayments: (id: string) =>
      id === "order_broken"
        ? Promise.reject(new Error("razorpay 500"))
        : Promise.resolve(orders[id] ?? []),
    paymentRefunds: () => Promise.resolve([{ id: "rfnd_dash", payment_id: "pay_back" }]),
    refund: (id: string) => Promise.resolve({ id, status: "processed" }),
  } as unknown as Razorpay;
  const d: ReconcileDeps = {
    razorpay: api,
    reportKeys: (present) => {
      calls.push(`keys ${present}`);
      return Promise.resolve();
    },
    claimPayments: () => Promise.resolve(payments),
    claimRefunds: () => Promise.resolve([{ refund_id: "r", razorpay_refund_id: "rfnd_1" }]),
    recordOrder: (payment, order) => {
      calls.push(`record ${payment} ${order}`);
      return Promise.resolve(order);
    },
    apply: (event) => {
      calls.push(`apply ${Object.keys(event)[0]} ${(event.payment ?? event.refund)!.id}`);
      return Promise.resolve("booked");
    },
  };
  return { d, calls };
}

Deno.test("applies what was paid, finds orders we lost and chases refunds", async () => {
  const { d, calls } = setUp([
    { payment_id: "a", order_id: "order_paid" },
    { payment_id: "b", order_id: "order_broken" },
    { payment_id: "orphan", order_id: null },
    { payment_id: "never", order_id: null },
    { payment_id: "c", order_id: "order_refunded" },
  ]);
  const totals = await (await handleReconcile(d)).json();
  assertEquals(totals, { keys: true, orders: 3, refunds: 1, failed: 1 });
  assertEquals(calls, [
    "keys true",
    "apply payment pay_ok",
    "record orphan order_found",
    "apply payment pay_late",
    "apply payment pay_back",
    "apply refund rfnd_dash",
    "apply refund rfnd_1",
  ]);
});

Deno.test("without keys it only says so", async () => {
  const { d, calls } = setUp([{ payment_id: "a", order_id: "order_paid" }]);
  d.razorpay = undefined;
  assertEquals(await (await handleReconcile(d)).json(), { keys: false });
  assertEquals(calls, ["keys false"]);
});
