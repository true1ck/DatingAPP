import { assertEquals, assertRejects } from "@std/assert";
import type { CashfreeClient } from "../_shared/cashfree.ts";
import { AppError } from "../_shared/http.ts";
import type { VerificationResult } from "../_shared/verification.ts";
import { MAX_SELFIE, type SelfieDeps, takeSelfie } from "./handler.ts";

const REF = "11111111-1111-4111-8111-111111111111";
// The smallest JPEG the metadata stripper accepts.
const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xda, 0x00, 0x02, 0x11, 0xff, 0xd9]);
const picture = (bytes: Uint8Array<ArrayBuffer> = JPEG) => new Blob([bytes]);

function fake(provider = "manual", over: Partial<SelfieDeps> = {}) {
  const stored: string[] = [];
  const steps: string[] = [];
  const failed: VerificationResult[] = [];
  const deps: SelfieDeps = {
    find: () => Promise.resolve({ verification_id: "v1", provider }),
    store: (id) => {
      stored.push(id);
      return Promise.resolve();
    },
    step: (_ref, step) => {
      steps.push(step);
      return Promise.resolve();
    },
    checkSent: (id) => {
      steps.push(`check ${id}`);
      return Promise.resolve();
    },
    fail: (result) => {
      failed.push(result);
      return Promise.resolve();
    },
    cashfree: () => null,
    ...over,
  };
  return { deps, stored, steps, failed };
}

const code = async (run: Promise<unknown>) => (await assertRejects(() => run, AppError)).code;

Deno.test("a manual check stores the selfie and waits for a call", async () => {
  const t = fake();
  assertEquals(await takeSelfie(REF, picture(), t.deps), { step: "call" });
  assertEquals([t.stored, t.steps], [["v1"], ["call"]]);
});

Deno.test("only a JPEG of a sensible size is taken", async () => {
  const t = fake();
  assertEquals(await code(takeSelfie("nope", picture(), t.deps)), "not_found");
  assertEquals(await code(takeSelfie(REF, "selfie.jpg", t.deps)), "invalid_image");
  assertEquals(await code(takeSelfie(REF, picture(new Uint8Array(0)), t.deps)), "invalid_image");
  const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47]);
  assertEquals(await code(takeSelfie(REF, picture(png), t.deps)), "invalid_image");
  const cut = JPEG.slice(0, 5);
  assertEquals(await code(takeSelfie(REF, picture(cut), t.deps)), "invalid_image");
  const huge = new Uint8Array(MAX_SELFIE + 1);
  assertEquals(await code(takeSelfie(REF, picture(huge), t.deps)), "too_large");
  assertEquals(t.stored, []);
});

Deno.test("one face is needed when something can count them", async () => {
  for (const count of [0, 2]) {
    const t = fake("manual", { faces: () => Promise.resolve(count) });
    assertEquals(await code(takeSelfie(REF, picture(), t.deps)), "no_face");
    assertEquals(t.stored, []);
  }
  // A counter that fails leaves it to staff.
  const down = fake("manual", { faces: () => Promise.reject(new Error("down")) });
  assertEquals(await takeSelfie(REF, picture(), down.deps), { step: "call" });
});

Deno.test("cashfree checks liveness, and hands doubt to a person", async () => {
  const run = (liveness: CashfreeClient["liveness"]) => {
    const t = fake("cashfree", { cashfree: () => ({ liveness }) as CashfreeClient });
    return takeSelfie(REF, picture(), t.deps).then((result) => ({ result, ...t }));
  };
  const live = await run(() => Promise.resolve("live"));
  assertEquals(live.result, { step: "digilocker" });
  const dead = await run(() => Promise.resolve("not_live"));
  assertEquals(dead.result, { step: "done" });
  assertEquals([dead.failed[0].failureReason, dead.failed[0].passed], ["liveness", false]);
  assertEquals((await run(() => Promise.resolve("unclear"))).result, { step: "call" });
  assertEquals((await run(() => Promise.reject(new Error("503")))).result, { step: "call" });
});

Deno.test("cashfree without keys stores nothing", async () => {
  const t = fake("cashfree");
  assertEquals(await code(takeSelfie(REF, picture(), t.deps)), "verification_unavailable");
  assertEquals(t.stored, []);
});

Deno.test("a selfie like a banned member's waits for a person, live or not", async () => {
  const live = () => Promise.resolve("live" as const);
  const run = async (lookAlikes: SelfieDeps["lookAlikes"]) => {
    const t = fake("cashfree", {
      cashfree: () => ({ liveness: live }) as unknown as CashfreeClient,
      lookAlikes,
    });
    return [await takeSelfie(REF, picture(), t.deps), t.steps];
  };
  assertEquals(await run(() => Promise.resolve(0)), [{ step: "digilocker" }, ["digilocker"]]);
  assertEquals(await run(() => Promise.resolve(1)), [{ step: "call" }, ["call"]]);
  // Nor does a comparison that could not be made let it through by itself.
  assertEquals(await run(() => Promise.reject(new Error("down"))), [{ step: "call" }, ["call"]]);
});

Deno.test("a later selfie check is compared and left for staff", async () => {
  const seen: string[] = [];
  const t = fake("check", {
    lookAlikes: (id) => {
      seen.push(id);
      return Promise.resolve(0);
    },
  });
  assertEquals(await takeSelfie(REF, picture(), t.deps), { step: "call" });
  assertEquals([t.stored, t.steps, seen], [["v1"], ["check v1"], ["v1"]]);
});
