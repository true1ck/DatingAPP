import { assertEquals, assertRejects } from "@std/assert";
import { Webhook } from "standardwebhooks";
import { sendOtpViaMsg91 } from "../_shared/msg91.ts";
import { handleSendSms, type SendSmsDeps } from "./handler.ts";

const secret = "v1,whsec_" + btoa("a-test-secret-that-is-long-enough");

function signedRequest(payload: unknown, signWith = secret): Request {
  const body = JSON.stringify(payload);
  const id = "msg_1";
  const at = new Date();
  const signature = new Webhook(signWith.replace(/^v1,whsec_/, "")).sign(id, at, body);
  return new Request("http://local/auth-send-sms", {
    method: "POST",
    body,
    headers: {
      "webhook-id": id,
      "webhook-timestamp": String(Math.floor(at.getTime() / 1000)),
      "webhook-signature": signature,
    },
  });
}

/** What Auth will answer the app with: it reads the body of a 200. */
async function refusal(response: Response): Promise<number> {
  assertEquals(response.status, 200);
  return (await response.json()).error.http_code;
}

function fakeDeps(overrides: Partial<SendSmsDeps> = {}) {
  const sent: [string, string][] = [];
  const deps: SendSmsDeps = {
    hookSecret: secret,
    isPhoneBlocked: () => Promise.resolve(false),
    consumeOtpQuota: () => Promise.resolve(true),
    reserve: () => Promise.resolve({ id: "send-1" }),
    report: () => Promise.resolve(),
    sendOtp: (phone, otp) => {
      sent.push([phone, otp]);
      return Promise.resolve();
    },
    ...overrides,
  };
  return { deps, sent };
}

const payload = {
  user: { id: "u1", phone: "919876543210" },
  sms: { otp: "123456", phone: "919876543210" },
};

Deno.test("sends the code to the E.164 number", async () => {
  const { deps, sent } = fakeDeps();
  const response = await handleSendSms(signedRequest(payload), deps);
  assertEquals(response.status, 200);
  assertEquals(sent, [["+919876543210", "123456"]]);
});

Deno.test("refuses an unsigned or wrongly signed call", async () => {
  const { deps, sent } = fakeDeps();
  const other = "v1,whsec_" + btoa("some-other-secret-that-is-long-enough");
  assertEquals((await handleSendSms(signedRequest(payload, other), deps)).status, 401);
  const unsigned = new Request("http://local", { method: "POST", body: JSON.stringify(payload) });
  assertEquals((await handleSendSms(unsigned, deps)).status, 401);
  assertEquals(sent.length, 0);
});

Deno.test("only texts Indian mobile numbers", async () => {
  const { deps, sent } = fakeDeps();
  const foreign = { user: { id: "u1", phone: "14155550100" }, sms: { otp: "123456" } };
  assertEquals(await refusal(await handleSendSms(signedRequest(foreign), deps)), 422);
  assertEquals(sent.length, 0);
});

Deno.test("a number change sends nothing, to either number", async () => {
  const { deps, sent } = fakeDeps();
  const change = { ...payload, sms: { otp: "123456", phone: "919800000000" } };
  assertEquals(await refusal(await handleSendSms(signedRequest(change), deps)), 403);
  assertEquals(sent.length, 0);
});

Deno.test("a blocked number gets no code", async () => {
  const { deps, sent } = fakeDeps({ isPhoneBlocked: () => Promise.resolve(true) });
  assertEquals(await refusal(await handleSendSms(signedRequest(payload), deps)), 403);
  assertEquals(sent.length, 0);
});

Deno.test("stops at the hourly limit", async () => {
  const { deps, sent } = fakeDeps({ consumeOtpQuota: () => Promise.resolve(false) });
  assertEquals(await refusal(await handleSendSms(signedRequest(payload), deps)), 429);
  assertEquals(sent.length, 0);
});

Deno.test("reports a provider failure without leaking it", async () => {
  const { deps } = fakeDeps({ sendOtp: () => Promise.reject(new Error("boom")) });
  const response = await handleSendSms(signedRequest(payload), deps);
  assertEquals(response.status, 200);
  assertEquals((await response.json()).error, { http_code: 500, message: "sms_failed" });
});

Deno.test("MSG91 request carries the template variable and treats type:error as failure", async () => {
  let seen: { url: string; body: Record<string, unknown> } | undefined;
  const ok: typeof fetch = (url, init) => {
    seen = { url: String(url), body: JSON.parse(String(init?.body)) };
    return Promise.resolve(Response.json({ type: "success" }));
  };
  const config = { authKey: "k", templateId: "t", otpVar: "code" };
  await sendOtpViaMsg91(config, "+919876543210", "123456", ok);
  assertEquals(seen?.url, "https://control.msg91.com/api/v5/flow");
  assertEquals(seen?.body.recipients, [{ mobiles: "919876543210", code: "123456" }]);

  const refused: typeof fetch = () =>
    Promise.resolve(Response.json({ type: "error", message: "bad template" }));
  await assertRejects(
    () => sendOtpViaMsg91(config, "+919876543210", "123456", refused),
    Error,
    "bad template",
  );
});

Deno.test("the daily and per-address limits refuse before anything is sent", async () => {
  for (const [refused, status] of [["daily_cap", 503], ["ip_limit", 429]] as const) {
    const { deps, sent } = fakeDeps({ reserve: () => Promise.resolve({ refused }) });
    assertEquals(await refusal(await handleSendSms(signedRequest(payload), deps)), status);
    assertEquals(sent.length, 0);
  }
});

Deno.test("the address and the account are passed on, and the result is counted", async () => {
  const seen: unknown[] = [];
  const { deps } = fakeDeps({
    reserve: (ip, userId) => {
      seen.push([ip, userId]);
      return Promise.resolve({ id: "send-7" });
    },
    report: (id, ok) => {
      seen.push([id, ok]);
      return Promise.resolve();
    },
  });
  await handleSendSms(
    signedRequest({ ...payload, metadata: { ip_address: "203.0.113.5" } }),
    deps,
  );
  assertEquals(seen, [["203.0.113.5", "u1"], ["send-7", true]]);

  seen.length = 0;
  const failing = { ...deps, sendOtp: () => Promise.reject(new Error("down")) };
  assertEquals(await refusal(await handleSendSms(signedRequest(payload), failing)), 500);
  assertEquals(seen, [[null, "u1"], ["send-7", false]]);
});
