// Identity verification (plan section 12). The provider (HyperVerge or IDfy) is
// not chosen yet: `sandbox` stands in for it outside production. A real
// provider implements the same two methods.
import { hmacHex, safeEqual } from "./crypto.ts";
import { AppError } from "./http.ts";
import { type Env, processEnv, standIn } from "./stage.ts";

export interface VerificationResult {
  ref: string;
  passed: boolean;
  liveness: boolean;
  faceScore: number | null;
  nameMatch: boolean | null;
  /** From the ID document, YYYY-MM-DD. */
  dob: string | null;
  docLast4: string | null;
  legalName: string | null;
  gender: string | null;
  failureReason: string | null;
  /** JPEG, kept 30 days to compare profile photos against. */
  selfie: Uint8Array | null;
}

export interface VerificationProvider {
  name: string;
  createSession(ref: string): Promise<{ sessionToken: string; sdkConfig: Record<string, unknown> }>;
  /** Throws `bad_signature` unless the call really came from the provider. */
  parseWebhook(headers: Headers, rawBody: string): Promise<VerificationResult>;
}

const text = (value: unknown) => (typeof value === "string" && value !== "" ? value : null);

/**
 * Signed like a real provider's webhook, so nothing passes without the secret:
 * x-sandbox-signature = HMAC-SHA256(secret, "<x-sandbox-timestamp>.<body>").
 */
export function sandboxProvider(secret: string, now = () => Date.now()): VerificationProvider {
  return {
    name: "sandbox",
    createSession: (ref) =>
      Promise.resolve({ sessionToken: crypto.randomUUID(), sdkConfig: { sandbox: true, ref } }),
    async parseWebhook(headers, rawBody) {
      const at = headers.get("x-sandbox-timestamp") ?? "";
      const signature = headers.get("x-sandbox-signature") ?? "";
      const fresh = Math.abs(now() / 1000 - Number(at)) <= 300;
      if (!fresh || !safeEqual(signature, await hmacHex(secret, `${at}.${rawBody}`))) {
        throw new AppError("bad_signature", "Bad signature.", 401);
      }

      const body = JSON.parse(rawBody);
      const dob = text(body.dob);
      if (!text(body.ref) || (dob && !/^\d{4}-\d{2}-\d{2}$/.test(dob))) {
        throw new AppError("invalid_payload", "Unreadable result.");
      }
      return {
        ref: body.ref,
        passed: body.status === "passed",
        liveness: body.liveness_passed === true,
        faceScore: typeof body.face_match_score === "number" ? body.face_match_score : null,
        nameMatch: typeof body.name_match === "boolean" ? body.name_match : null,
        dob,
        docLast4: text(body.doc_last4),
        legalName: text(body.legal_name),
        gender: text(body.gender),
        failureReason: text(body.failure_reason),
        selfie: text(body.selfie_base64)
          ? Uint8Array.from(atob(body.selfie_base64), (c) => c.charCodeAt(0))
          : null,
      };
    },
  };
}

export function providerFromEnv(env: Env = processEnv): VerificationProvider {
  const name = env("VERIFICATION_PROVIDER");
  const secret = env("SANDBOX_WEBHOOK_SECRET");
  // The sandbox passes whoever its secret holder says, so it is a stand-in.
  if (name === "sandbox" && secret && standIn("verification", env)) {
    return sandboxProvider(secret);
  }
  console.error("no usable verification provider", name ?? "unset");
  throw new AppError(
    "verification_unavailable",
    "Verification isn't available right now. Try again later.",
    503,
    true,
  );
}

/** The host's VERIFICATION_PROVIDER if it is set, else app_config verification_mode. */
export function chosenProvider(configured: unknown, env: Env = processEnv): string {
  return env("VERIFICATION_PROVIDER") ||
    (typeof configured === "string" && configured ? configured : "manual");
}

export const unavailable = () =>
  new AppError(
    "verification_unavailable",
    "Verification isn't available right now. Try again later.",
    503,
    true,
  );

/** The sandbox, chosen by the database instead of the environment. */
export function sandboxFromEnv(env: Env = processEnv): VerificationProvider {
  return providerFromEnv((name) => name === "VERIFICATION_PROVIDER" ? "sandbox" : env(name));
}
