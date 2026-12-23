import { assertEquals, assertRejects, assertThrows } from "@std/assert";
import { keptFields, razorpay, RazorpayError, razorpayFromEnv } from "./razorpay.ts";

const env = (values: Record<string, string>) => (name: string) => values[name];

Deno.test("no keys, no account; a stand-in address only where stand-ins are allowed", () => {
  assertEquals(razorpayFromEnv(env({ RAZORPAY_KEY_ID: "k" })), null);
  assertEquals(razorpayFromEnv(env({ RAZORPAY_KEY_SECRET: "s" })), null);
  const keys = { RAZORPAY_KEY_ID: "k", RAZORPAY_KEY_SECRET: "s" };
  assertEquals(razorpayFromEnv(env(keys))!.baseUrl, "https://api.razorpay.com");
  const fake = { ...keys, RAZORPAY_BASE_URL: "http://fakes/razorpay" };
  assertThrows(() => razorpayFromEnv(env({ ...fake, MILA_ENV: "production" })), Error, "stand-ins");
  assertEquals(
    razorpayFromEnv(env({
      ...fake,
      MILA_ENV: "local",
      ALLOW_STAND_INS: "yes",
      STAND_IN_PAYMENTS: "yes",
    }))!.baseUrl,
    "http://fakes/razorpay",
  );
});

Deno.test("payer details are dropped from what is kept", () => {
  assertEquals(
    keptFields({ id: "pay_1", email: "a@b.test", contact: "+91", vpa: "x@upi", card_id: "c" }),
    { id: "pay_1" },
  );
  assertEquals(keptFields(null), undefined);
});

function client(answers: [number, unknown][]) {
  const calls: { url: string; init: RequestInit }[] = [];
  const fetchFn = ((url: string, init: RequestInit) => {
    calls.push({ url, init });
    const [status, body] = answers.shift()!;
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  }) as unknown as typeof fetch;
  const api = razorpay({ keyId: "k", keySecret: "s", baseUrl: "http://rzp" }, fetchFn);
  return { api, calls };
}

Deno.test("an order asks for automatic capture with our id as its receipt", async () => {
  const { api, calls } = client([[200, { id: "order_1" }]]);
  assertEquals(
    await api.createOrder({ amountPaise: 39900, receipt: "our-id", notes: { a: "b" } }),
    { id: "order_1" },
  );
  assertEquals(calls[0].url, "http://rzp/v1/orders");
  assertEquals(
    (calls[0].init.headers as Record<string, string>).authorization,
    `Basic ${btoa("k:s")}`,
  );
  assertEquals(JSON.parse(String(calls[0].init.body)), {
    amount: 39900,
    currency: "INR",
    receipt: "our-id",
    payment_capture: 1,
    notes: { a: "b" },
  });
});

Deno.test("a refund carries our id; lists are read and filtered", async () => {
  const { api, calls } = client([
    [200, { id: "rfnd_1", status: "pending" }],
    [200, { items: [{ id: "order_1", receipt: "r" }, { id: "order_2", receipt: "other" }] }],
  ]);
  assertEquals(await api.createRefund("pay_1", 100, "ref-1"), { id: "rfnd_1", status: "pending" });
  assertEquals(calls[0].url, "http://rzp/v1/payments/pay_1/refund");
  assertEquals(JSON.parse(String(calls[0].init.body)), {
    amount: 100,
    receipt: "ref-1",
    notes: { refund_id: "ref-1" },
  });
  assertEquals(await api.ordersByReceipt("r"), [{ id: "order_1" }]);
});

Deno.test("a refusal keeps Razorpay's status and words", async () => {
  const { api } = client([[400, { error: { description: "amount too high" } }], [502, "bad"]]);
  const refused = await assertRejects(() => api.refund("rfnd_1"), RazorpayError);
  assertEquals([refused.status, refused.description], [400, "amount too high"]);
  const broken = await assertRejects(() => api.orderPayments("o"), RazorpayError);
  assertEquals(broken.status, 502);
});
