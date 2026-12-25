import { assertEquals, assertRejects } from "@std/assert";
import { hmacHex } from "../_shared/crypto.ts";
import { AppError } from "../_shared/http.ts";
import { handleRazorpayWebhook, type WebhookDeps, webhookReady } from "./handler.ts";

const secret = "a-webhook-secret";

const captured = {
  entity: "event",
  event: "payment.captured",
  account_id: "acc_1",
  created_at: 1_800_000_000,
  payload: {
    payment: {
      entity: {
        id: "pay_1",
        order_id: "order_1",
        amount: 39900,
        currency: "INR",
        status: "captured",
        email: "someone@example.test",
        contact: "+919800000000",
        vpa: "someone@upi",
        card: { last4: "1111" },
      },
    },
  },
};

async function request(body: string, headers: Record<string, string> = {}, key = secret) {
  return new Request("http://local", {
    method: "POST",
    body,
    headers: { "x-razorpay-signature": await hmacHex(key, body), ...headers },
  });
}

function deps(result = "booked") {
  const stored: [string, Record<string, unknown>][] = [];
  const d: WebhookDeps = {
    secret,
    record: (id, event) => {
      stored.push([id, event]);
      return Promise.resolve(result);
    },
  };
  return { d, stored };
}

const status = (error: unknown) => (error as AppError).status;

Deno.test("a wrong, missing or altered signature is 401 and nothing is stored", async () => {
  const { d, stored } = deps();
  const body = JSON.stringify(captured);
  const forged = await request(body, {}, "guess");
  assertEquals(status(await assertRejects(() => handleRazorpayWebhook(forged, d))), 401);
  const unsigned = new Request("http://local", { method: "POST", body });
  assertEquals(status(await assertRejects(() => handleRazorpayWebhook(unsigned, d))), 401);
  const altered = new Request("http://local", {
    method: "POST",
    body: body.replace("39900", "1"),
    headers: { "x-razorpay-signature": await hmacHex(secret, body) },
  });
  assertEquals(status(await assertRejects(() => handleRazorpayWebhook(altered, d))), 401);
  assertEquals(stored, []);
});

Deno.test("a signed event is stored under its id without personal details", async () => {
  const { d, stored } = deps();
  const response = await handleRazorpayWebhook(
    await request(JSON.stringify(captured), { "x-razorpay-event-id": "evt_1" }),
    d,
  );
  assertEquals(response.status, 200);
  assertEquals(await response.json(), { ok: true, result: "booked" });
  assertEquals(stored[0][0], "evt_1");
  assertEquals(stored[0][1].payload, {
    payment: {
      entity: {
        id: "pay_1",
        order_id: "order_1",
        amount: 39900,
        currency: "INR",
        status: "captured",
      },
    },
  });
  assertEquals(stored[0][1].event, "payment.captured");
});

Deno.test("without an event id the same body gets the same one", async () => {
  const { d, stored } = deps();
  await handleRazorpayWebhook(await request(JSON.stringify(captured)), d);
  await handleRazorpayWebhook(await request(JSON.stringify(captured)), d);
  assertEquals(stored[0][0], stored[1][0]);
  assertEquals(stored[0][0].startsWith("sha256:"), true);
});

Deno.test("anything stored is answered 200, whatever came of it", async () => {
  const { d } = deps("error");
  const response = await handleRazorpayWebhook(await request(JSON.stringify(captured)), d);
  assertEquals(response.status, 200);
});

Deno.test("if it can't be stored the failure reaches Razorpay, which sends again", async () => {
  const { d } = deps();
  d.record = () => Promise.reject(new Error("database down"));
  const body = await request(JSON.stringify(captured));
  await assertRejects(() => handleRazorpayWebhook(body, d), Error, "database down");
});

Deno.test("a signed body that isn't an object is refused, and no secret means 503", async () => {
  const { d, stored } = deps();
  const text = await request("not json");
  assertEquals(status(await assertRejects(() => handleRazorpayWebhook(text, d))), 400);
  const off = await request("{}");
  assertEquals(
    status(await assertRejects(() => handleRazorpayWebhook(off, { ...d, secret: undefined }))),
    503,
  );
  assertEquals(stored, []);
});

Deno.test("an uptime monitor learns only whether payments can be heard", async () => {
  assertEquals(webhookReady("whsec").status, 200);
  assertEquals(await webhookReady("whsec").json(), { ok: true });
  assertEquals(webhookReady(undefined).status, 503);
});
