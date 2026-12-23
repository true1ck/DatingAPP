import { assert, assertEquals, assertFalse, assertThrows } from "@std/assert";
import { fcmBaseUrl, googleOauthUrl } from "./fcm.ts";
import { AppError } from "./http.ts";
import { msg91BaseUrl } from "./msg91.ts";
import { resendBaseUrl } from "./resend.ts";
import { type Env, isProduction, standIn, vendorUrl } from "./stage.ts";
import { providerFromEnv } from "./verification.ts";

const everyStandIn: Record<string, string> = {
  ALLOW_STAND_INS: "yes",
  STAND_IN_SMS: "yes",
  STAND_IN_EMAIL: "yes",
  STAND_IN_VERIFICATION: "yes",
  STAND_IN_PAYMENTS: "yes",
  STAND_IN_PUSH: "yes",
  MSG91_BASE_URL: "http://fakes:8200/msg91",
  RESEND_BASE_URL: "http://fakes:8200/resend",
  FCM_BASE_URL: "http://fakes:8200/fcm",
  GOOGLE_OAUTH_BASE_URL: "http://fakes:8200/google",
  VERIFICATION_PROVIDER: "sandbox",
  SANDBOX_WEBHOOK_SECRET: "s",
};

const env = (stage: string | undefined, extra: Record<string, string> = {}): Env => (name) =>
  name === "MILA_ENV" ? stage : { ...everyStandIn, ...extra }[name];

Deno.test("only local and ci are not production", () => {
  for (const stage of [undefined, "", "production", "staging", "dev", "LOCAL", "local "]) {
    assert(isProduction(env(stage)), `${stage}`);
  }
  assertFalse(isProduction(env("local")));
  assertFalse(isProduction(env("ci")));
});

Deno.test("a stand-in needs the stage, the master switch and its own switch", () => {
  assert(standIn("sms", env("ci")));
  assertFalse(standIn("sms", env("ci", { ALLOW_STAND_INS: "true" })));
  assertFalse(standIn("sms", env("ci", { STAND_IN_SMS: "" })));
  assertFalse(standIn("sms", env(undefined)));
});

Deno.test("with MILA_ENV unset every helper refuses its stand-in", () => {
  const unset = env(undefined);
  assertThrows(() => msg91BaseUrl(unset), Error, "MSG91_BASE_URL");
  assertThrows(() => resendBaseUrl(unset), Error, "RESEND_BASE_URL");
  assertThrows(() => fcmBaseUrl(unset), Error, "FCM_BASE_URL");
  assertThrows(() => googleOauthUrl(unset), Error, "GOOGLE_OAUTH_BASE_URL");
  const error = assertThrows(() => providerFromEnv(unset), AppError);
  assertEquals([error.code, error.status], ["verification_unavailable", 503]);
});

Deno.test("the real address is always allowed", () => {
  const none: Env = () => undefined;
  assertEquals(msg91BaseUrl(none), "https://control.msg91.com");
  assertEquals(resendBaseUrl(none), "https://api.resend.com");
  assertEquals(fcmBaseUrl(none), "https://fcm.googleapis.com");
  assertEquals(googleOauthUrl(none), "https://oauth2.googleapis.com");
  assertEquals(
    vendorUrl("sms", "X", "https://a.example", () => "https://a.example/"),
    "https://a.example",
  );
  assertThrows(() => vendorUrl("sms", "X", "https://a.example", () => "https://b.example"));
});

Deno.test("locally the stand-ins are used, once switched on", () => {
  assertEquals(msg91BaseUrl(env("local")), "http://fakes:8200/msg91");
  assertEquals(fcmBaseUrl(env("local")), "http://fakes:8200/fcm");
  assertThrows(() => fcmBaseUrl(env("local", { STAND_IN_PUSH: "no" })), Error, "FCM_BASE_URL");
  assertEquals(providerFromEnv(env("local")).name, "sandbox");
  assertThrows(() => providerFromEnv(env("local", { STAND_IN_VERIFICATION: "no" })), AppError);
  assertThrows(() => providerFromEnv(env("local", { SANDBOX_WEBHOOK_SECRET: "" })), AppError);
  assertThrows(() => providerFromEnv(env("local", { VERIFICATION_PROVIDER: "" })), AppError);
});
