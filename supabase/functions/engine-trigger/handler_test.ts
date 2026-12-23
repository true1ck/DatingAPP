import { assertEquals, assertRejects, assertThrows } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import { engineRequest, handleTrigger, type TriggerDeps } from "./handler.ts";

const id = "550e8400-e29b-41d4-a716-446655440000";

function request(body: unknown = { kind: "weekly", city_code: "blr" }) {
  return new Request("http://local", { method: "POST", body: JSON.stringify(body) });
}

function fake(over: Partial<TriggerDeps> = {}) {
  const sent: { url: string; headers: Record<string, string>; body: unknown }[] = [];
  const deps: TriggerDeps = {
    isCron: () => false,
    requireReviewer: () => Promise.resolve(),
    cityExists: (code) => Promise.resolve(code === "blr"),
    engine: { url: "http://engine/", secret: "s" },
    fetch: (url, init) => {
      sent.push({
        url,
        headers: init.headers as Record<string, string>,
        body: JSON.parse(init.body as string),
      });
      return Promise.resolve(new Response('{"accepted":true}', { status: 202 }));
    },
    ...over,
  };
  return { deps, sent };
}

async function code(promise: Promise<unknown>) {
  return (await assertRejects(() => promise, AppError)).code;
}

Deno.test("passes a run on with the engine secret", async () => {
  const { deps, sent } = fake();
  const response = await handleTrigger(request(), deps);
  assertEquals([response.status, await response.json()], [202, { accepted: true }]);
  assertEquals(sent[0].url, "http://engine/runs");
  assertEquals(sent[0].headers["x-engine-secret"], "s");
  assertEquals(sent[0].body, { kind: "weekly", city_code: "blr" });
});

Deno.test("only pg_cron skips the reviewer check", async () => {
  const refuse = () => Promise.reject(new AppError("not_allowed", "no", 403));
  const staff = fake({ requireReviewer: refuse });
  assertEquals(await code(handleTrigger(request(), staff.deps)), "not_allowed");
  assertEquals(staff.sent.length, 0);

  const cron = fake({ requireReviewer: refuse, isCron: () => true });
  await handleTrigger(request({ kind: "event", city_code: "blr", event_id: id }), cron.deps);
  assertEquals(cron.sent[0].body, { kind: "event", city_code: "blr", event_id: id });
});

Deno.test("checks what it passes on", () => {
  assertEquals(engineRequest({ kind: "notes", intro_ids: [id] }).path, "/notes");
  for (
    const bad of [
      {},
      { kind: "weekly" },
      { kind: "weekly", city_code: "BLR; drop" },
      { kind: "event", city_code: "blr" },
      { kind: "notes", intro_ids: [] },
      { kind: "notes", intro_ids: ["1"] },
    ]
  ) {
    assertThrows(() => engineRequest(bad), AppError);
  }
});

Deno.test("a test run is passed on for manual runs only", () => {
  const manual = { kind: "manual", city_code: "blr" };
  assertEquals(engineRequest({ ...manual, test: true }).body, { ...manual, test: true } as const);
  assertEquals(engineRequest({ ...manual, test: false }).body, manual);
  for (
    const bad of [
      { kind: "weekly", city_code: "blr", test: true },
      { kind: "event", city_code: "blr", event_id: id, test: true },
      { kind: "notes", intro_ids: [id], test: true },
      { ...manual, test: "yes" },
      { ...manual, test: 1 },
    ]
  ) {
    assertThrows(() => engineRequest(bad), AppError);
  }
});

Deno.test("says when the city is unknown or the engine is missing or down", async () => {
  const unknown = request({ kind: "weekly", city_code: "zzz" });
  assertEquals(await code(handleTrigger(unknown, fake().deps)), "invalid_request");
  assertEquals(
    await code(handleTrigger(request(), fake({ engine: undefined }).deps)),
    "engine_not_configured",
  );
  const down = fake({ fetch: () => Promise.reject(new TypeError("refused")) });
  assertEquals(await code(handleTrigger(request(), down.deps)), "engine_unavailable");
  const failing = fake({
    fetch: () => Promise.resolve(new Response("trace", { status: 500 })),
  });
  assertEquals(await code(handleTrigger(request(), failing.deps)), "engine_unavailable");
});
