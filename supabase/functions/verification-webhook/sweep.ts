// Moves Cashfree checks on. Run once a minute while any is waiting, and when
// Cashfree calls. Cashfree's message is only a nudge: what happened is always
// read back from its API, so nothing in the message is believed.
import type { CashfreeClient, IdDocument, IdRecord } from "../_shared/cashfree.ts";
import type { VerificationResult } from "../_shared/verification.ts";

export interface Waiting {
  verification_id: string;
  user_id: string;
  ref: string;
  first_name: string | null;
  link_id: string | null;
  /** What the link asked for; Aadhaar when it doesn't say. */
  document?: IdDocument | null;
}

export interface SweepDeps {
  claim(): Promise<Waiting[]>;
  cashfree: CashfreeClient | null;
  loadSelfie(userId: string, verificationId: string): Promise<Uint8Array | null>;
  step(ref: string, step: "checking" | "call", state?: Record<string, unknown>): Promise<void>;
  /** Applies it, and erases the account if the person is under age. */
  decide(result: VerificationResult): Promise<void>;
}

/** Below this the faces differ; from PASS they match; between, a person looks. */
export const FAIL_BELOW = 0.5;
export const PASS_FROM = 0.8;

const failed = (ref: string, reason: string, score: number | null): VerificationResult => ({
  ref,
  passed: false,
  liveness: true,
  faceScore: score,
  nameMatch: null,
  dob: null,
  docLast4: null,
  legalName: null,
  gender: null,
  failureReason: reason,
  selfie: null,
});

const passed = (check: Waiting, doc: IdRecord, score: number): VerificationResult => ({
  ref: check.ref,
  passed: true,
  liveness: true,
  faceScore: score,
  nameMatch: doc.name && check.first_name
    ? doc.name.trim().toLowerCase().startsWith(check.first_name.trim().toLowerCase())
    : null,
  dob: doc.dob,
  docLast4: doc.last4,
  legalName: doc.name,
  gender: doc.gender,
  failureReason: null,
  selfie: null,
});

async function settle(check: Waiting, client: CashfreeClient, deps: SweepDeps): Promise<boolean> {
  const status = await client.linkStatus(check.link_id!);
  if (status === "denied") {
    await deps.decide(failed(check.ref, "document", null));
    return true;
  }
  // Still open, or the link ran out: the member can ask for a new one.
  if (status !== "authenticated") return false;

  await deps.step(check.ref, "checking");
  const doc = await client.record(check.link_id!, check.document ?? "aadhaar");
  const selfie = await deps.loadSelfie(check.user_id, check.verification_id);
  if (!doc?.dob || !doc.photo || !selfie) {
    await deps.step(check.ref, "call");
    return true;
  }
  const score = await client.faceMatch(selfie, doc.photo);
  if (score !== null && score < FAIL_BELOW) {
    await deps.decide(failed(check.ref, "face_mismatch", score));
  } else if (score === null || score < PASS_FROM) {
    await deps.step(check.ref, "call", { face_score: score });
  } else {
    await deps.decide(passed(check, doc, score));
  }
  return true;
}

export async function sweep(deps: SweepDeps): Promise<{ claimed: number; settled: number }> {
  if (!deps.cashfree) return { claimed: 0, settled: 0 };
  const waiting = await deps.claim();
  let settled = 0;
  for (const check of waiting) {
    if (!check.link_id) continue;
    try {
      if (await settle(check, deps.cashfree, deps)) settled++;
    } catch (error) {
      // Claimed again in under a minute.
      console.error("verification_check_failed", error instanceof Error ? error.message : "");
    }
  }
  return { claimed: waiting.length, settled };
}
