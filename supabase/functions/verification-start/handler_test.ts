import { assertEquals, assertRejects } from "@std/assert";
import type { CashfreeClient } from "../_shared/cashfree.ts";
import { AppError } from "../_shared/http.ts";
import { type StartDeps, type Started, startVerification } from "./handler.ts";

const vars = (values: Record<string, string>) => (name: string) => values[name];
const sandboxOn = {
  MILA_ENV: "local",
  ALLOW_STAND_INS: "yes",
  STAND_IN_VERIFICATION: "yes",
  SANDBOX_WEBHOOK_SECRET: "s",
};

const cashfree = (over: Partial<CashfreeClient> = {}) =>
  ({
    createLink: (id: string) => Promise.resolve(`https://digilocker.example/${id}`),
    ...over,
  }) as CashfreeClient;

function fake(
  env: Record<string, string>,
  config: Record<string, unknown> = {},
  over: Partial<StartDeps> = {},
  state: Started["provider_state"] = {},
  step = "selfie",
) {
  const calls: unknown[] = [];
  let n = 0;
  const deps: StartDeps = {
    env: vars(env),
    config: () =>
      Promise.resolve({
        verification_mode: "manual",
        verification_call_window: "10:00-20:00",
        site_url: "https://mila.example/",
        ...config,
      }),
    start: (provider, ref) => {
      calls.push(["start", provider]);
      return Promise.resolve({ ref, step, provider_state: state });
    },
    saveState: (_ref, saved) => {
      calls.push(["save", saved]);
      return Promise.resolve();
    },
    cashfree: () => cashfree(),
    now: () => Date.parse("2026-01-01T12:00:00Z"),
    newId: () => `id-${++n}`,
    ...over,
  };
  return { deps, calls };
}

Deno.test("manual is the way unless something else is switched on", async () => {
  const t = fake({});
  assertEquals(await startVerification(t.deps), {
    provider: "manual",
    session_token: "id-2",
    sdk_config: { ref: "id-1", steps: ["selfie", "call"], call_window: "10:00-20:00" },
  });
  assertEquals(t.calls, [["start", "manual"]]);
});

Deno.test("the sandbox passes nobody unless it is a stand-in outside production", async () => {
  const on = fake(sandboxOn, { verification_mode: "sandbox" });
  const started = await startVerification(on.deps);
  assertEquals(started.sdk_config, { sandbox: true, ref: "id-1" });

  // MILA_ENV unset means production, whichever way the sandbox was chosen.
  const production = { ...sandboxOn, MILA_ENV: "" };
  for (
    const t of [
      fake(production, { verification_mode: "sandbox" }),
      fake({ ...production, VERIFICATION_PROVIDER: "sandbox" }),
    ]
  ) {
    const error = await assertRejects(() => startVerification(t.deps), AppError);
    assertEquals([error.code, error.status], ["verification_unavailable", 503]);
    assertEquals(t.calls, []);
  }
});

Deno.test("the host's setting wins over the database's", async () => {
  const t = fake({ VERIFICATION_PROVIDER: "manual" }, { verification_mode: "sandbox" });
  assertEquals((await startVerification(t.deps)).provider, "manual");
  const odd = fake({ VERIFICATION_PROVIDER: "hyperverge" });
  await assertRejects(() => startVerification(odd.deps), AppError);
});

Deno.test("cashfree needs its keys and a site to return to", async () => {
  for (
    const t of [
      fake({ VERIFICATION_PROVIDER: "cashfree" }, {}, { cashfree: () => null }),
      fake({ VERIFICATION_PROVIDER: "cashfree" }, { site_url: "" }),
    ]
  ) {
    await assertRejects(() => startVerification(t.deps), AppError);
    assertEquals(t.calls, []);
  }
});

Deno.test("cashfree opens a DigiLocker link and renews a stale one", async () => {
  const fresh = fake({ VERIFICATION_PROVIDER: "cashfree" });
  const started = await startVerification(fresh.deps);
  assertEquals(started.sdk_config, {
    ref: "id-1",
    steps: ["selfie", "digilocker"],
    digilocker_url: "https://digilocker.example/id-2",
    return_url: "https://mila.example/verified",
    document: "aadhaar",
  });
  assertEquals(fresh.calls[1], ["save", {
    digilocker_url: "https://digilocker.example/id-2",
    link_id: "id-2",
    linked_at: "2026-01-01T12:00:00.000Z",
    document: "aadhaar",
  }]);

  const recent = fake({ VERIFICATION_PROVIDER: "cashfree" }, {}, {}, {
    digilocker_url: "https://digilocker.example/old",
    linked_at: "2026-01-01T11:55:00Z",
  }, "digilocker");
  const same = await startVerification(recent.deps);
  assertEquals(
    (same.sdk_config as Record<string, unknown>).digilocker_url,
    "https://digilocker.example/old",
  );
  assertEquals(recent.calls.length, 1);

  const stale = fake({ VERIFICATION_PROVIDER: "cashfree" }, {}, {}, {
    digilocker_url: "https://digilocker.example/old",
    linked_at: "2026-01-01T11:00:00Z",
  }, "digilocker");
  await startVerification(stale.deps);
  assertEquals(stale.calls.length, 2);
});

Deno.test("a driving licence asks for a link of its own", async () => {
  const asked: string[] = [];
  const t = fake(
    { VERIFICATION_PROVIDER: "cashfree" },
    {},
    {
      document: "driving_licence",
      cashfree: () =>
        cashfree({
          createLink: (id: string, _return: string, document: string) => {
            asked.push(document);
            return Promise.resolve(`https://digilocker.example/${id}`);
          },
        }),
    },
    // A link still fresh, but for Aadhaar.
    { digilocker_url: "https://digilocker.example/old", linked_at: "2026-01-01T11:59:00Z" },
    "digilocker",
  );
  const started = await startVerification(t.deps);
  assertEquals(asked, ["driving_licence"]);
  assertEquals(
    (started.sdk_config as Record<string, unknown>).document,
    "driving_licence",
  );
});

Deno.test("a check already waiting for a call gets no new link", async () => {
  const t = fake({ VERIFICATION_PROVIDER: "cashfree" }, {}, {}, {}, "call");
  await startVerification(t.deps);
  assertEquals(t.calls.length, 1);
});
