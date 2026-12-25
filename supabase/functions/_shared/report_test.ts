import { assertEquals, assertStringIncludes } from "@std/assert";
import { frames, parseDsn, reportError, resetLimit, scrub } from "./report.ts";
import { AppError, errorResponse } from "./http.ts";
import cases from "./scrub_cases.json" with { type: "json" };

Deno.test("messages are scrubbed of what may be someone's", () => {
  for (const c of cases) assertEquals(scrub(c.in), c.out, c.in);
  assertEquals(scrub("x".repeat(400)).length, 300);
});

Deno.test("a DSN names the address and the key", () => {
  assertEquals(parseDsn("https://pub@o1.ingest.example.test/42"), {
    url: "https://o1.ingest.example.test/api/42/envelope/",
    key: "pub",
  });
  assertEquals(
    parseDsn("https://pub@host.test/sentry/7")?.url,
    "https://host.test/sentry/api/7/envelope/",
  );
  assertEquals(parseDsn("https://host.test/7"), null);
  assertEquals(parseDsn("not a dsn"), null);
});

Deno.test("the stack reads oldest first, with paths from the functions folder", () => {
  const stack = [
    "Error: boom",
    "    at handle (file:///home/deno/functions/push-send/handler.ts:10:3)",
    "    at async file:///home/deno/functions/_shared/http.ts:80:14",
  ].join("\n");
  assertEquals(frames(stack), [
    { filename: "_shared/http.ts", lineno: 80, colno: 14 },
    { function: "handle", filename: "push-send/handler.ts", lineno: 10, colno: 3 },
  ]);
});

function capture() {
  const calls: { url: string; init: RequestInit }[] = [];
  const fetchFn: typeof fetch = (url, init) => {
    calls.push({ url: String(url), init: init! });
    return Promise.resolve(new Response("{}"));
  };
  return { calls, fetchFn };
}

const env = (values: Record<string, string>) => (name: string) => values[name];

Deno.test("an error is sent as one envelope with no request and no values", async () => {
  resetLimit();
  const { calls, fetchFn } = capture();
  const error = new Error("database: Key (phone)=(+919812345678) already exists");
  await reportError(error, "auth-verify", env({ SENTRY_DSN: "https://k@s.test/1" }), fetchFn);
  assertEquals(calls.length, 1);
  assertEquals(calls[0].url, "https://s.test/api/1/envelope/");
  assertStringIncludes(
    (calls[0].init.headers as Record<string, string>)["x-sentry-auth"],
    "sentry_key=k",
  );
  const [header, item, event] = String(calls[0].init.body).trim().split("\n").map((l) =>
    JSON.parse(l)
  );
  assertEquals(header.event_id, event.event_id);
  assertEquals(item, { type: "event" });
  assertEquals(event.tags, { service: "functions", function: "auth-verify" });
  assertEquals(event.exception.values[0].value, "database: Key (phone)=([value]) already exists");
  assertEquals(event.environment, "production");
  assertEquals(Object.keys(event).includes("request"), false);
  assertEquals(Object.keys(event).includes("user"), false);
});

Deno.test("nothing is sent without a DSN, to plain http in production, or past the limit", async () => {
  resetLimit();
  const { calls, fetchFn } = capture();
  await reportError(new Error("x"), "f", env({}), fetchFn);
  await reportError(new Error("x"), "f", env({ SENTRY_DSN: "http://k@s.test/1" }), fetchFn);
  assertEquals(calls.length, 0);
  // Stand-ins run as local, and may use plain http.
  await reportError(
    new Error("x"),
    "f",
    env({ SENTRY_DSN: "http://k@s.test/1", MILA_ENV: "local" }),
    fetchFn,
  );
  assertEquals(calls.length, 1);
  const set = env({ SENTRY_DSN: "https://k@s.test/1" });
  for (let i = 0; i < 40; i++) await reportError(new Error("x"), "f", set, fetchFn, 5_000_000);
  assertEquals(calls.length, 31);
});

Deno.test("a failing report never fails the caller", async () => {
  resetLimit();
  await reportError(
    new Error("x"),
    "f",
    env({ SENTRY_DSN: "https://k@s.test/1" }),
    () => Promise.reject(new Error("offline")),
  );
});

Deno.test("only errors nobody expected are reported", async () => {
  resetLimit();
  const { calls, fetchFn } = capture();
  const original = globalThis.fetch;
  globalThis.fetch = fetchFn;
  const before = Deno.env.get("SENTRY_DSN");
  Deno.env.set("SENTRY_DSN", "https://k@s.test/1");
  try {
    const expected = errorResponse(new AppError("nope", "No.", 400), "f");
    const unexpected = errorResponse(new TypeError("boom"), "f");
    await expected.body?.cancel();
    await unexpected.body?.cancel();
    await new Promise((resolve) => setTimeout(resolve, 0));
    assertEquals(calls.length, 1);
    assertStringIncludes(String(calls[0].init.body), "TypeError");
  } finally {
    globalThis.fetch = original;
    if (before === undefined) Deno.env.delete("SENTRY_DSN");
    else Deno.env.set("SENTRY_DSN", before);
  }
});
