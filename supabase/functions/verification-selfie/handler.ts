// Takes the selfie in a manual or Cashfree check. It is stored by the server,
// kept 30 days, and seen only by staff and the face comparison.
import type { CashfreeClient } from "../_shared/cashfree.ts";
import { AppError } from "../_shared/http.ts";
import { sniff, stripMetadata } from "../_shared/image.ts";
import { unavailable, type VerificationResult } from "../_shared/verification.ts";

export const MAX_SELFIE = 5 * 1024 * 1024;

export interface Check {
  verification_id: string;
  provider: string;
}

export interface SelfieDeps {
  /** verification_for_selfie: throws not_found or already_done. */
  find(ref: string): Promise<Check>;
  /** How many faces, or null when nothing here can tell; staff judge then. */
  faces?: (jpeg: Uint8Array) => Promise<number>;
  store(verificationId: string, jpeg: Uint8Array): Promise<void>;
  /** Moves the check on and notes that the selfie is in. */
  step(ref: string, step: "digilocker" | "call"): Promise<void>;
  /** Notes that a later selfie check's picture is in and waits for staff. */
  checkSent(checkId: string): Promise<void>;
  /** How many banned faces it looks like; absent without a photo provider. */
  lookAlikes?: (selfieId: string, jpeg: Uint8Array) => Promise<number>;
  fail(result: VerificationResult): Promise<void>;
  cashfree(): CashfreeClient | null;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const tooLarge = () => new AppError("too_large", "Choose a picture under 5 MB.");
const invalid = () => new AppError("invalid_image", "That picture couldn't be read. Take another.");

export async function takeSelfie(
  ref: unknown,
  file: unknown,
  deps: SelfieDeps,
): Promise<{ step: "digilocker" | "call" | "done" }> {
  if (typeof ref !== "string" || !uuid.test(ref)) {
    throw new AppError("not_found", "Start the check again.");
  }
  if (!(file instanceof Blob) || file.size === 0) throw invalid();
  if (file.size > MAX_SELFIE) throw tooLarge();
  const bytes = new Uint8Array(await file.arrayBuffer());
  if (sniff(bytes) !== "image/jpeg") throw invalid();
  let jpeg: Uint8Array;
  try {
    jpeg = stripMetadata(bytes, "image/jpeg");
  } catch {
    throw invalid();
  }

  const check = await deps.find(ref);
  const client = check.provider === "cashfree" ? deps.cashfree() : null;
  if (check.provider === "cashfree" && !client) throw unavailable();

  if (deps.faces) {
    let count: number | null = null;
    try {
      count = await deps.faces(jpeg);
    } catch (error) {
      console.error("face_count_failed", error instanceof Error ? error.message : "");
    }
    if (count !== null && count !== 1) {
      throw new AppError("no_face", "We need one face, yours, clearly lit. Take another.");
    }
  }

  await deps.store(check.verification_id, jpeg);

  // A look-alike, or a comparison that could not be made, waits for a person.
  let clear = true;
  if (deps.lookAlikes) {
    try {
      clear = await deps.lookAlikes(check.verification_id, jpeg) === 0;
    } catch (error) {
      clear = false;
      console.error("face_search_failed", error instanceof Error ? error.message : "");
    }
  }

  // A check asked for later: staff compare it with the photos.
  if (check.provider === "check") {
    await deps.checkSent(check.verification_id);
    return { step: "call" };
  }
  if (!client) {
    await deps.step(ref, "call");
    return { step: "call" };
  }

  let live: "live" | "not_live" | "unclear" = "unclear";
  try {
    live = await client.liveness(jpeg);
  } catch (error) {
    console.error("cashfree_liveness_failed", error instanceof Error ? error.message : "");
  }
  if (live === "not_live") {
    await deps.fail({
      ref,
      passed: false,
      liveness: false,
      faceScore: null,
      nameMatch: null,
      dob: null,
      docLast4: null,
      legalName: null,
      gender: null,
      failureReason: "liveness",
      selfie: null,
    });
    return { step: "done" };
  }
  // Unsure, or the service is down: a person looks.
  const next = live === "live" && clear ? "digilocker" : "call";
  await deps.step(ref, next);
  return { step: next };
}
