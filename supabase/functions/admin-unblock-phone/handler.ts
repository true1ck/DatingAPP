// Lifts the under-age block on a number, for someone who was refused by mistake.
import { AppError } from "../_shared/http.ts";

export interface UnblockDeps {
  /** As `record_underage` hashed it. */
  hash(phoneE164: string): Promise<string>;
  unblock(phoneE164: string, hash: string, reason: string): Promise<void>;
}

/** "+91XXXXXXXXXX", however an Indian mobile number was typed; otherwise null. */
export function indianMobile(text: unknown): string | null {
  const plain = typeof text === "string" ? text.replace(/[\s()-]/g, "") : "";
  const found = /^(?:\+91|91|0)?([6-9]\d{9})$/.exec(plain);
  return found ? `+91${found[1]}` : null;
}

export async function unblock(
  body: Record<string, unknown>,
  deps: UnblockDeps,
): Promise<{ unblocked: true }> {
  const phone = indianMobile(body.phone);
  if (!phone) throw new AppError("invalid_phone", "Enter an Indian mobile number.");
  const reason = typeof body.reason === "string" ? body.reason.trim() : "";
  if (reason.length < 5 || reason.length > 500) {
    throw new AppError("reason_required", "Say why, in 5 to 500 characters.");
  }
  await deps.unblock(phone, await deps.hash(phone), reason);
  return { unblocked: true };
}
