import { json } from "../_shared/http.ts";
import type { VerificationProvider, VerificationResult } from "../_shared/verification.ts";

export interface WebhookDeps {
  provider: VerificationProvider;
  apply(result: VerificationResult): Promise<{
    outcome: "passed" | "failed" | "underage" | "duplicate" | "unknown";
    user_id?: string;
    verification_id?: string;
  }>;
  /** Blocks the hashed number, then removes the account and its files. */
  eraseUnderage(userId: string): Promise<void>;
  storeSelfie(userId: string, verificationId: string, jpeg: Uint8Array): Promise<void>;
}

// Any step may throw: the provider then retries, and every step can be repeated.
export async function handleWebhook(req: Request, deps: WebhookDeps): Promise<Response> {
  const result = await deps.provider.parseWebhook(req.headers, await req.text());
  const { outcome, user_id, verification_id } = await deps.apply(result);

  if (outcome === "underage" && user_id) {
    await deps.eraseUnderage(user_id);
  } else if (
    (outcome === "passed" || outcome === "duplicate") && result.passed && result.selfie &&
    user_id && verification_id
  ) {
    await deps.storeSelfie(user_id, verification_id, result.selfie);
  }
  return json({ ok: true });
}
