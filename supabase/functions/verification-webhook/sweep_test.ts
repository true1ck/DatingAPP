import { assertEquals } from "@std/assert";
import {
  type CashfreeClient,
  cashfreeFromEnv,
  type IdRecord,
  isoDate,
} from "../_shared/cashfree.ts";
import type { VerificationResult } from "../_shared/verification.ts";
import { sweep, type SweepDeps, type Waiting } from "./sweep.ts";

const check: Waiting = {
  verification_id: "v1",
  user_id: "u1",
  ref: "r1",
  first_name: "Asha",
  link_id: "l1",
};
const doc: IdRecord = {
  name: "Asha Rao",
  dob: "1996-02-03",
  gender: "woman",
  last4: "4321",
  photo: new Uint8Array([1]),
};

function fake(over: Partial<CashfreeClient> = {}) {
  const steps: unknown[] = [];
  const decided: VerificationResult[] = [];
  const deps: SweepDeps = {
    claim: () => Promise.resolve([check]),
    cashfree: {
      linkStatus: () => Promise.resolve("authenticated"),
      record: () => Promise.resolve(doc),
      faceMatch: () => Promise.resolve(0.93),
      ...over,
    } as CashfreeClient,
    loadSelfie: () => Promise.resolve(new Uint8Array([2])),
    step: (_ref, step) => {
      steps.push(step);
      return Promise.resolve();
    },
    decide: (result) => {
      decided.push(result);
      return Promise.resolve();
    },
  };
  return { deps, steps, decided };
}

Deno.test("a matching record passes with what the document says", async () => {
  const t = fake();
  assertEquals(await sweep(t.deps), { claimed: 1, settled: 1 });
  const [r] = t.decided;
  assertEquals(
    [r.passed, r.dob, r.docLast4, r.legalName, r.nameMatch, r.faceScore, r.gender],
    [true, "1996-02-03", "4321", "Asha Rao", true, 0.93, "woman"],
  );
});

Deno.test("different faces fail; doubt and gaps go to a person", async () => {
  const low = fake({ faceMatch: () => Promise.resolve(0.2) });
  await sweep(low.deps);
  assertEquals([low.decided[0].passed, low.decided[0].failureReason], [false, "face_mismatch"]);

  for (
    const over of [
      { faceMatch: () => Promise.resolve(0.6) },
      { faceMatch: () => Promise.resolve(null) },
      { record: () => Promise.resolve(null) },
      { record: () => Promise.resolve({ ...doc, photo: null }) },
      { record: () => Promise.resolve({ ...doc, dob: null }) },
    ]
  ) {
    const t = fake(over);
    await sweep(t.deps);
    assertEquals([t.steps, t.decided], [["checking", "call"], []]);
  }
});

Deno.test("an unfinished link waits, a refused one fails, an error is retried", async () => {
  for (const status of ["pending", "expired"] as const) {
    const t = fake({ linkStatus: () => Promise.resolve(status) });
    assertEquals(await sweep(t.deps), { claimed: 1, settled: 0 });
    assertEquals([t.steps, t.decided], [[], []]);
  }
  const denied = fake({ linkStatus: () => Promise.resolve("denied") });
  await sweep(denied.deps);
  assertEquals(denied.decided[0].failureReason, "document");

  const down = fake({ linkStatus: () => Promise.reject(new Error("502")) });
  assertEquals(await sweep(down.deps), { claimed: 1, settled: 0 });
});

Deno.test("without keys nothing is claimed", async () => {
  const t = fake();
  t.deps.cashfree = null;
  t.deps.claim = () => Promise.reject(new Error("not called"));
  assertEquals(await sweep(t.deps), { claimed: 0, settled: 0 });
});

Deno.test("cashfree answers are read into one shape", async () => {
  assertEquals(isoDate("03-02-1996"), "1996-02-03");
  assertEquals(isoDate("31-02-1996"), null);
  assertEquals(isoDate("1996"), null);

  const env = (values: Record<string, string>) => (name: string) => values[name];
  const keys = { CASHFREE_CLIENT_ID: "id", CASHFREE_CLIENT_SECRET: "secret" };
  assertEquals(cashfreeFromEnv(env({ CASHFREE_CLIENT_ID: "id" })), null);

  const seen: string[] = [];
  const answers: Record<string, unknown> = {
    "/verification/digilocker/document/AADHAAR?verification_id=l1": {
      status: "SUCCESS",
      name: "Asha Rao",
      dob: "03-02-1996",
      gender: "F",
      uid: "xxxxxxxx4321",
      photo_link: btoa("jpg"),
    },
    "/verification/digilocker/document/DRIVING_LICENSE?verification_id=l1": {
      status: "SUCCESS",
      name: "Asha Rao",
      date_of_birth: "1996-02-03",
      dl_number: "KA0120150007788",
      photo: btoa("jpg"),
    },
    "/verification/face-match": { status: "SUCCESS", face_match_score: 93 },
  };
  const client = cashfreeFromEnv(
    env({ ...keys, CASHFREE_ENV: "sandbox" }),
    ((url: string, init: RequestInit) => {
      seen.push(url);
      assertEquals(new Headers(init.headers).get("x-client-secret"), "secret");
      const path = url.replace("https://sandbox.cashfree.com", "");
      return Promise.resolve(new Response(JSON.stringify(answers[path])));
    }) as typeof fetch,
  )!;
  const aadhaar = await client.record("l1", "aadhaar");
  assertEquals(
    [aadhaar!.dob, aadhaar!.gender, aadhaar!.last4, aadhaar!.photo!.length],
    ["1996-02-03", "woman", "4321", 3],
  );
  const licence = await client.record("l1", "driving_licence");
  assertEquals(
    [licence!.name, licence!.dob, licence!.last4, licence!.photo!.length],
    ["Asha Rao", "1996-02-03", "7788", 3],
  );
  assertEquals(await client.faceMatch(new Uint8Array([1]), new Uint8Array([2])), 0.93);
  assertEquals(seen.every((url) => url.startsWith("https://sandbox.cashfree.com/")), true);
});

Deno.test("the record asked for is the one read back", async () => {
  const asked: string[] = [];
  const t = fake({
    record: (_link, document) => {
      asked.push(document);
      return Promise.resolve(doc);
    },
  });
  t.deps.claim = () => Promise.resolve([{ ...check, document: "driving_licence" }, check]);
  await sweep(t.deps);
  assertEquals(asked, ["driving_licence", "aadhaar"]);
});
