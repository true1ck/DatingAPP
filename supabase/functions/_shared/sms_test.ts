import { assertEquals, assertRejects, assertThrows } from "@std/assert";
import { smsSender, twilioBaseUrl } from "./sms.ts";
import type { Env } from "./stage.ts";

const env = (values: Record<string, string>): Env => (name) => values[name];

function recorder(status: number, body: unknown) {
  const calls: { url: string; headers: Headers; body: string }[] = [];
  const fetchFn = ((url: string, init: RequestInit) => {
    calls.push({ url, headers: new Headers(init.headers), body: String(init.body) });
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  }) as typeof fetch;
  return { calls, fetchFn };
}

const twilio = {
  SMS_PROVIDER: "twilio",
  TWILIO_ACCOUNT_SID: "AC123",
  TWILIO_AUTH_TOKEN: "secret",
  TWILIO_MESSAGING_SERVICE_SID: "MG456",
};

Deno.test("nothing is sent by a vendor that isn't fully configured", () => {
  assertEquals(smsSender(env({})), null);
  assertEquals(smsSender(env({ SMS_PROVIDER: "twilio", TWILIO_ACCOUNT_SID: "AC" })), null);
  assertEquals(smsSender(env({ SMS_PROVIDER: "pigeon", MSG91_AUTH_KEY: "k" })), null);
  assertEquals(smsSender(env({ MSG91_AUTH_KEY: "k" }))?.name, "msg91");
  assertEquals(smsSender(env(twilio))?.name, "twilio");
});

Deno.test("twilio sends the code and other texts through the messaging service", async () => {
  const { calls, fetchFn } = recorder(201, { sid: "SM1" });
  await smsSender(env(twilio), fetchFn)!.code("+919876543210", "123456");
  await smsSender(env(twilio), fetchFn)!
    .send("+919876543210", { templateId: null, variables: {}, text: "Mila: hello" });
  assertEquals(calls[0].url, "https://api.twilio.com/2010-04-01/Accounts/AC123/Messages.json");
  assertEquals(calls[0].headers.get("authorization"), `Basic ${btoa("AC123:secret")}`);
  const first = new URLSearchParams(calls[0].body);
  assertEquals([first.get("To"), first.get("MessagingServiceSid")], ["+919876543210", "MG456"]);
  assertEquals(first.get("Body")!.startsWith("123456 is your Mila sign-in code"), true);
  const second = new URLSearchParams(calls[1].body);
  assertEquals([second.get("MessagingServiceSid"), second.get("Body")], ["MG456", "Mila: hello"]);
});

Deno.test("a refusal is an error that doesn't quote the number", async () => {
  const { fetchFn } = recorder(400, { code: 21211, message: "+919876543210 is not valid" });
  const error = await assertRejects(
    () => smsSender(env(twilio), fetchFn)!.code("+919876543210", "123456"),
    Error,
    "twilio send failed: 400 21211",
  );
  assertEquals(error.message.includes("98765"), false);
});

Deno.test("twilio's stand-in is refused unless switched on", () => {
  assertThrows(
    () => twilioBaseUrl(env({ TWILIO_BASE_URL: "http://fakes:8200/twilio" })),
    Error,
    "TWILIO_BASE_URL",
  );
});
