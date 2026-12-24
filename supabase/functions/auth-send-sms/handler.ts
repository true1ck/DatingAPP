// Supabase Auth "Send SMS" hook. Auth generates the code; we deliver it.
import { Webhook } from "standardwebhooks";
import { json } from "../_shared/http.ts";

export interface SendSmsDeps {
  /** As configured in Auth: "v1,whsec_<base64>". */
  hookSecret: string;
  isPhoneBlocked(phoneE164: string): Promise<boolean>;
  /** Counts one send; false once the member is over 5 an hour. */
  consumeOtpQuota(userId: string): Promise<boolean>;
  /**
   * Takes one send from the day's allowance and the address's hourly one. Part
   * of the day's is kept for numbers that already have an account.
   */
  reserve(
    ipAddress: string | null,
    userId: string,
  ): Promise<{ id?: string; refused?: "daily_cap" | "ip_limit" }>;
  /** How it went, for the failure watch. */
  report(id: string, ok: boolean): Promise<void>;
  sendOtp(phoneE164: string, otp: string): Promise<void>;
}

interface HookPayload {
  user: { id: string; phone?: string };
  /** `phone` is where Auth wants the code to go. */
  sms: { otp: string; phone?: string };
  /** The caller's address, as Auth saw it. */
  metadata?: { ip_address?: string };
}

const e164 = (phone: string | undefined) => (phone ? `+${phone.replace(/^\+/, "")}` : "");

// A refusal for the member. Auth passes the code and message on only when the
// hook itself answers 200; any other status reaches the app as a bare 500.
const hookError = (code: number, message: string) => json({ error: { http_code: code, message } });

// Not from Auth, or not readable: nothing to pass on.
const rejected = (status: number, message: string) =>
  json({ error: { http_code: status, message } }, status);

export async function handleSendSms(req: Request, deps: SendSmsDeps): Promise<Response> {
  const raw = await req.text();
  let payload: HookPayload;
  try {
    const webhook = new Webhook(deps.hookSecret.replace(/^v1,whsec_/, ""));
    payload = webhook.verify(raw, Object.fromEntries(req.headers)) as HookPayload;
  } catch {
    return rejected(401, "bad_signature");
  }

  const userId = payload.user?.id;
  const otp = payload.sms?.otp;
  const current = e164(payload.user?.phone);
  const phone = e164(payload.sms?.phone) || current;
  if (!userId || !otp || !phone) return rejected(400, "invalid_payload");
  // The two differ only for a number change, which v1 doesn't offer (a database
  // trigger refuses it too). Refusing here means no SMS is paid for.
  if (current && phone !== current) {
    return hookError(403, "Contact support to change your phone number.");
  }
  if (!/^\+91[6-9]\d{9}$/.test(phone)) {
    // The launch cities are in India; this also stops SMS-pumping to costly numbers.
    return hookError(422, "Enter an Indian mobile number.");
  }

  let reserved: string | undefined;
  try {
    if (await deps.isPhoneBlocked(phone)) {
      return hookError(403, "This number can't be used to sign up right now.");
    }
    if (!(await deps.consumeOtpQuota(userId))) {
      return hookError(429, "Too many codes requested. Try again in an hour.");
    }
    const slot = await deps.reserve(payload.metadata?.ip_address || null, userId);
    if (slot.refused === "ip_limit") {
      return hookError(429, "Too many codes requested from this network. Try again later.");
    }
    if (!slot.id) {
      return hookError(503, "Sign-in codes aren't available right now. Try again later.");
    }
    reserved = slot.id;
    await deps.sendOtp(phone, otp);
  } catch (error) {
    console.error("sms_failed", error instanceof Error ? error.message : "unknown");
    if (reserved) await note(deps, reserved, false);
    return hookError(500, "sms_failed");
  }
  await note(deps, reserved, true);
  return json({});
}

// The text has already gone or failed; failing to count it must not change that.
async function note(deps: SendSmsDeps, id: string, ok: boolean): Promise<void> {
  try {
    await deps.report(id, ok);
  } catch (error) {
    console.error("sms_report_failed", error instanceof Error ? error.message : "unknown");
  }
}
