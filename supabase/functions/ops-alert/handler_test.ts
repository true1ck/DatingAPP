import { assert, assertEquals, assertRejects, assertStringIncludes } from "@std/assert";
import { channelsFromEnv } from "./channels.ts";
import { alertTitle } from "./titles.ts";
import { type Alert, type Channels, handleOpsAlert } from "./handler.ts";

const p0: Alert = { id: "a1", kind: "sos", severity: "p0", text: "Someone needs help" };
const warn: Alert = { id: "a2", kind: "disk", severity: "warn", text: "Disk is filling" };

function run(alerts: Alert[], channels: Channels) {
  const recorded: [string, boolean][] = [];
  const response = handleOpsAlert({
    claim: () => Promise.resolve([...alerts]),
    record: (id, delivered) => {
      recorded.push([id, delivered]);
      return Promise.resolve();
    },
    channels,
  });
  return { response, recorded };
}

function spies(failing: (keyof Channels)[] = []) {
  const sent: string[] = [];
  const channel = (name: keyof Channels) => (alert: Alert) => {
    if (failing.includes(name)) return Promise.reject(new Error("down"));
    sent.push(`${name}:${alert.id}`);
    return Promise.resolve();
  };
  return {
    sent,
    channels: { webhook: channel("webhook"), sms: channel("sms"), email: channel("email") },
  };
}

Deno.test("a P0 goes to every channel, a warning skips SMS", async () => {
  const { sent, channels } = spies();
  const { response, recorded } = run([warn, p0], channels);
  assertEquals(await (await response).json(), { claimed: 2, delivered: 2 });
  assertEquals(sent.sort(), ["email:a1", "email:a2", "sms:a1", "webhook:a1", "webhook:a2"]);
  assertEquals(recorded.sort(), [["a1", true], ["a2", true]]);
});

Deno.test("a warning uses SMS when it is the only channel", async () => {
  const { sent, channels } = spies();
  await (await run([warn], { sms: channels.sms }).response).body?.cancel();
  assertEquals(sent, ["sms:a2"]);
});

Deno.test("one channel getting through is delivered, none is not", async () => {
  const some = spies(["webhook"]);
  const first = run([p0], some.channels);
  await (await first.response).body?.cancel();
  assertEquals(first.recorded, [["a1", true]]);

  const none = spies(["webhook", "sms", "email"]);
  const second = run([p0], none.channels);
  await (await second.response).body?.cancel();
  assertEquals(second.recorded, [["a1", false]]);

  const unset = run([p0], {});
  await (await unset.response).body?.cancel();
  assertEquals(unset.recorded, [["a1", false]]);
});

const real = {
  ALERT_WEBHOOK_URL: "https://hooks.example.test/x",
  ONCALL_PHONES: "+910000000009, +910000000008",
  MSG91_AUTH_KEY: "k",
  MSG91_ALERT_TEMPLATE_ID: "t",
  ONCALL_EMAILS: "oncall@example.test",
  RESEND_API_KEY: "r",
  EMAIL_FROM: "alerts@example.test",
};

function recordingFetch() {
  const calls: { url: string; body: Record<string, unknown> }[] = [];
  const fetchFn: typeof fetch = (url, init) => {
    calls.push({ url: String(url), body: JSON.parse(String(init?.body)) });
    return Promise.resolve(Response.json({ type: "success" }));
  };
  return { calls, fetchFn };
}

Deno.test("sends Slack-style JSON, a template with no free text, and an email", async () => {
  const { calls, fetchFn } = recordingFetch();
  const channels = channelsFromEnv((n) => real[n as keyof typeof real], fetchFn);
  await channels.webhook!(p0);
  await channels.sms!(p0);
  await channels.email!(p0);

  assertEquals(calls.map((c) => c.url), [
    "https://hooks.example.test/x",
    "https://control.msg91.com/api/v5/flow",
    "https://control.msg91.com/api/v5/flow",
    "https://api.resend.com/emails",
  ]);
  assertStringIncludes(String(calls[0].body.text), "[P0] Someone needs help");
  assertEquals(calls[1].body.recipients, [{ mobiles: "910000000009", kind: "sos" }]);
  assertEquals(calls[3].body.to, ["oncall@example.test"]);
});

Deno.test("a subject and a text say what the alert is, not its code", async () => {
  const { calls, fetchFn } = recordingFetch();
  const channels = channelsFromEnv((n) => real[n as keyof typeof real], fetchFn);
  const late: Alert = { id: "a3", kind: "review_late", severity: "warn", text: "Waiting." };
  await channels.sms!(late);
  await channels.email!(late);
  assertEquals(calls[0].body.recipients, [{ mobiles: "910000000009", kind: "reviews are late" }]);
  assertEquals(calls[2].body.subject, "[WARN] Mila alert: reviews are late");
  // One not listed still reads as words; each listed fits a registered text.
  assertEquals(alertTitle("something_new"), "something new");
  for (const kind of ["reported_has_dates", "sms_ip_near", "cron_stale", "access_change"]) {
    assert(alertTitle(kind).length <= 30, kind);
    assert(!alertTitle(kind).includes("_"), kind);
  }
});

Deno.test("leaves out channels that are not configured", () => {
  assertEquals(Object.keys(channelsFromEnv(() => undefined)), []);
});

Deno.test("in production, SMS and email refuse any other vendor address", async () => {
  const { calls, fetchFn } = recordingFetch();
  const env: Record<string, string> = {
    ...real,
    MSG91_BASE_URL: "http://fakes:8200/msg91",
    RESEND_BASE_URL: "http://fakes:8200/resend",
    ALLOW_STAND_INS: "yes",
    STAND_IN_SMS: "yes",
    STAND_IN_EMAIL: "yes",
  };
  const channels = channelsFromEnv((n) => env[n], fetchFn); // MILA_ENV unset
  await assertRejects(async () => await channels.sms!(p0), Error, "MSG91_BASE_URL");
  await assertRejects(async () => await channels.email!(p0), Error, "RESEND_BASE_URL");
  assertEquals(calls, []);
});
