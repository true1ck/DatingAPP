import { assertEquals, assertRejects, assertThrows } from "@std/assert";
import { classifierFromEnv, readVerdict } from "./classify.ts";
import { handleScreen, type ScreenDeps, type ScreenItem, type Verdict } from "./handler.ts";

const item = (id: string, text = "hello"): ScreenItem => ({
  message_id: id,
  transcript: [{ from: "B", text: "hi" }, { from: "A", text }],
});

async function run(items: ScreenItem[], classify?: ScreenDeps["classify"]) {
  const recorded: [string, Verdict][] = [];
  let claims = 0;
  const response = await handleScreen({
    claim: () => {
      claims += 1;
      return Promise.resolve(items);
    },
    record: (id, verdict) => {
      recorded.push([id, verdict]);
      return Promise.resolve();
    },
    classify,
  });
  return { recorded, claims, body: await response.json() };
}

Deno.test("without a model nothing is claimed", async () => {
  const { claims, body } = await run([item("1")]);
  assertEquals(claims, 0);
  assertEquals(body, { skipped: "not_configured" });
});

Deno.test("each verdict is recorded, and a failure is left to be tried again", async () => {
  const { recorded, body } = await run(
    [item("1"), item("2", "send money"), item("3", "boom")],
    (transcript) => {
      const last = transcript.at(-1)!.text;
      if (last === "boom") return Promise.reject(new Error("classifier: 529"));
      return Promise.resolve(last === "send money" ? "scam" : "ok");
    },
  );
  assertEquals(recorded, [["1", "ok"], ["2", "scam"]]);
  assertEquals(body, { claimed: 3, ok: 1, flagged: 1, failed: 1 });
});

const env = (values: Record<string, string>) => (name: string) => values[name];
const configured = { ANTHROPIC_API_KEY: "test-key", CHAT_SCREEN_MODEL: "configured-model" };
const reply = (verdict: string, stop_reason = "end_turn") => ({
  stop_reason,
  content: [{ type: "thinking" }, { type: "text", text: JSON.stringify({ verdict }) }],
});

Deno.test("it is off without both a key and a model", () => {
  assertEquals(classifierFromEnv(env({ ANTHROPIC_API_KEY: "test-key" })), undefined);
  assertEquals(classifierFromEnv(env({ CHAT_SCREEN_MODEL: "configured-model" })), undefined);
});

Deno.test("it asks the configured model for one of three words", async () => {
  const calls: { url: string; headers: Headers; body: Record<string, unknown> }[] = [];
  const classify = classifierFromEnv(env(configured), (url, init) => {
    calls.push({
      url: String(url),
      headers: new Headers(init?.headers),
      body: JSON.parse(String(init?.body)),
    });
    return Promise.resolve(Response.json(reply("harassment")));
  })!;
  assertEquals(await classify(item("1", "you fool").transcript), "harassment");
  assertEquals(calls[0].url, "https://api.anthropic.com/v1/messages");
  assertEquals(calls[0].headers.get("x-api-key"), "test-key");
  assertEquals(calls[0].headers.get("anthropic-version"), "2023-06-01");
  assertEquals(calls[0].body.model, "configured-model");
  assertEquals(
    (calls[0].body.messages as { content: string }[])[0].content,
    JSON.stringify(item("1", "you fool").transcript),
  );
});

Deno.test("an error answer is an error", async () => {
  const classify = classifierFromEnv(
    env(configured),
    () => Promise.resolve(new Response("busy", { status: 529 })),
  )!;
  await assertRejects(() => classify(item("1").transcript), Error, "classifier: 529");
});

Deno.test("answers are read strictly, and a refusal goes to a person", () => {
  assertEquals(readVerdict(reply("scam")), "scam");
  assertEquals(readVerdict({ stop_reason: "refusal", content: [] }), "unclear");
  assertThrows(() => readVerdict(reply("scam", "max_tokens")), Error, "max_tokens");
  assertThrows(() => readVerdict(reply("maybe")), Error, "unreadable");
  assertThrows(() => readVerdict({ stop_reason: "end_turn", content: [] }), Error, "unreadable");
});

Deno.test("another address needs the stand-in switched on", () => {
  const values = { ...configured, ANTHROPIC_BASE_URL: "http://fakes.test/anthropic" };
  assertThrows(() => classifierFromEnv(env(values)), Error, "ANTHROPIC_BASE_URL");
  const local = { ...values, MILA_ENV: "local", ALLOW_STAND_INS: "yes", STAND_IN_AI: "yes" };
  assertEquals(typeof classifierFromEnv(env(local)), "function");
});
