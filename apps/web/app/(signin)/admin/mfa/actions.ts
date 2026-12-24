"use server";

import { redirect } from "next/navigation";
import { requireViewer } from "@/lib/auth";
import { errorText } from "@/lib/errors";
import { createClient } from "@/lib/supabase/server";

export type MfaState = {
  error?: string | null;
  /** Shown once, while a new authenticator is being set up. */
  enrol?: { factorId: string; qr: string; secret: string };
};

const messages = {
  mfa_verification_failed: "That code didn't match. Use the newest one.",
  mfa_challenge_expired: "That took too long. Enter the newest code.",
  mfa_verification_rejected: "Too many wrong codes. Sign in again later.",
  mfa_totp_enroll_not_enabled: "Authenticator codes are switched off on this server.",
  mfa_totp_verify_not_enabled: "Authenticator codes are switched off on this server.",
  over_request_rate_limit: "Too many tries. Wait a minute.",
};

// Not requireStaff: this is where staff go to satisfy it.
async function staffClient() {
  const viewer = await requireViewer();
  if (viewer.roles.length === 0) redirect("/no-access");
  if (viewer.sessionExpired) redirect("/login?status=expired");
  return createClient();
}

export async function secondFactor(previous: MfaState, formData: FormData): Promise<MfaState> {
  const supabase = await staffClient();

  if (formData.get("intent") === "enrol") {
    const factors = await supabase.auth.mfa.listFactors();
    // A half-finished set-up would block a new one.
    for (const factor of factors.data?.all ?? []) {
      if (factor.factor_type === "totp" && factor.status === "unverified") {
        await supabase.auth.mfa.unenroll({ factorId: factor.id });
      }
    }
    const { data, error } = await supabase.auth.mfa.enroll({
      factorType: "totp",
      friendlyName: "Mila admin",
    });
    if (error) return { error: errorText(messages, error.code) };
    return { enrol: { factorId: data.id, qr: data.totp.qr_code, secret: data.totp.secret } };
  }

  const { error } = await supabase.auth.mfa.challengeAndVerify({
    factorId: String(formData.get("factor_id") ?? ""),
    code: String(formData.get("code") ?? "").replace(/\s/g, ""),
  });
  if (error) return { enrol: previous.enrol, error: errorText(messages, error.code) };
  redirect("/admin");
}

/**
 * Removes the signed-in person's own authenticator, after its current code. The
 * sign-in service asks for a session that has passed the second step.
 */
export async function removeFactor(_: MfaState, formData: FormData): Promise<MfaState> {
  const supabase = await staffClient();
  const factorId = String(formData.get("factor_id") ?? "");
  const checked = await supabase.auth.mfa.challengeAndVerify({
    factorId,
    code: String(formData.get("code") ?? "").replace(/\s/g, ""),
  });
  if (checked.error) return { error: errorText(messages, checked.error.code) };
  const { error } = await supabase.auth.mfa.unenroll({ factorId });
  if (error) return { error: errorText(messages, error.code) };
  // The session says at once that it has no second step any more.
  await supabase.auth.refreshSession();
  redirect("/admin/mfa?removed=1");
}
