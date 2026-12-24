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
  const reported: [string, boolean][] = [];
  const pending: Promise<unknown>[] = [];
  const deps: SendSmsDeps = {
    hookSecret: secret,
    canSend: true,
    isPhoneBlocked: () => Promise.resolve(false),
    reserve: () => Promise.resolve({ id: "send-1", send: true }),
    report: (id, ok) => {
      reported.push([id, ok]);
      return Promise.resolve();
    },
    sendOtp: (phone, otp) => {
      sent.push([phone, otp]);
      return Promise.resolve();
    },
    later: (work) => void pending.push(work),
    ...overrides,
  };
  return { deps, sent, reported, pending };
}

/** Status and body, which is all an asker learns. */
async function answered(deps: SendSmsDeps): Promise<[number, string]> {
  const response = await handleSendSms(signedRequest(payload), deps);
  return [response.status, await response.text()];
}

const payload = {
  user: { id: "u1", phone: "919876543210" },
  sms: { otp: "123456", phone: "919876543210" },
};

Deno.test("sends the code to the E.164 number", async () => {
  const { deps, sent, pending } = fakeDeps();
  const response = await handleSendSms(signedRequest(payload), deps);
  assertEquals(response.status, 200);
  await Promise.all(pending);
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

Deno.test("a blocked number is counted and answered like any other, and gets no text", async () => {
  const asked: boolean[] = [];
  const reserve: SendSmsDeps["reserve"] = ({ blocked }) => {
    asked.push(blocked);
    return Promise.resolve({ id: "send-1", send: !blocked });
  };
  const ordinary = fakeDeps({ reserve });
  const blocked = fakeDeps({ reserve, isPhoneBlocked: () => Promise.resolve(true) });
  assertEquals(await answered(blocked.deps), await answered(ordinary.deps));
  assertEquals(await answered(blocked.deps), [200, "{}"]);
  await Promise.all(blocked.pending);
  assertEquals([blocked.sent.length, blocked.reported.length], [0, 0]);
  assertEquals(asked, [true, false, true]);
});

Deno.test("with new numbers' part of the day used, the answer is that of a sent code", async () => {
  const full = fakeDeps({ reserve: () => Promise.resolve({ id: "send-1", send: false }) });
  assertEquals(await answered(full.deps), await answered(fakeDeps().deps));
  await Promise.all(full.pending);
  assertEquals(full.sent.length, 0);
});

Deno.test("a blocked number still runs out of codes as any other does", async () => {
  for (const blocked of [true, false]) {
    const { deps, sent } = fakeDeps({
      isPhoneBlocked: () => Promise.resolve(blocked),
      reserve: () => Promise.resolve({ refused: "number_limit" }),
    });
    assertEquals(await refusal(await handleSendSms(signedRequest(payload), deps)), 429);
    assertEquals(sent.length, 0);
  }
});

Deno.test("the limits refuse before anything is sent", async () => {
  for (
    const [refused, status] of [
      ["daily_cap", 503],
      ["ip_limit", 429],
      ["number_limit", 429],
      ["too_soon", 429],
    ] as const
  ) {
    const { deps, sent, pending } = fakeDeps({ reserve: () => Promise.resolve({ refused }) });
    assertEquals(await refusal(await handleSendSms(signedRequest(payload), deps)), status);
    assertEquals([sent.length, pending.length], [0, 0]);
  }
});

Deno.test("the answer waits for no vendor, and its refusal reaches staff only", async () => {
  // A number that is texted and one that isn't must answer alike, and as fast.
  const stuck = fakeDeps({ sendOtp: () => new Promise(() => {}) });
  assertEquals(await answered(stuck.deps), [200, "{}"]);
  const failing = fakeDeps({ sendOtp: () => Promise.reject(new Error("boom")) });
  assertEquals(await answered(failing.deps), [200, "{}"]);
  await Promise.all(failing.pending);
  assertEquals(failing.reported, [["send-1", false]]);
});

Deno.test("with no vendor every number fails alike, before anything is counted", async () => {
  let counted = 0;
  const reserve = () => Promise.resolve({ id: `send-${++counted}`, send: true });
  for (const blocked of [true, false]) {
    const { deps, sent } = fakeDeps({
      canSend: false,
      reserve,
      isPhoneBlocked: () => Promise.resolve(blocked),
    });
    const response = await handleSendSms(signedRequest(payload), deps);
    assertEquals((await response.json()).error, { http_code: 500, message: "sms_failed" });
    assertEquals(sent.length, 0);
  }
  assertEquals(counted, 0);
});

Deno.test("the address, number and account are passed on, and the result is counted", async () => {
  const seen: unknown[] = [];
  const { deps, reported, pending } = fakeDeps({
    reserve: (request) => {
      seen.push(request);
      return Promise.resolve({ id: "send-7", send: true });
    },
  });
  await handleSendSms(
    signedRequest({ ...payload, metadata: { ip_address: "203.0.113.5" } }),
    deps,
  );
  await handleSendSms(signedRequest(payload), deps);
  await Promise.all(pending);
  const request = { phone: "+919876543210", userId: "u1", blocked: false };
  assertEquals(seen, [
    { ...request, ipAddress: "203.0.113.5" },
    { ...request, ipAddress: null },
  ]);
  assertEquals(reported, [["send-7", true], ["send-7", true]]);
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
