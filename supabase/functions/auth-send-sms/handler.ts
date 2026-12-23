// Supabase Auth "Send SMS" hook. Auth generates the code; we deliver it.
import { Webhook } from "standardwebhooks";
import { json } from "../_shared/http.ts";

export interface SendSmsDeps {
  /** As configured in Auth: "v1,whsec_<base64>". */
  hookSecret: string;
  isPhoneBlocked(phoneE164: string): Promise<boolean>;
  /** Counts one send; false once the member is over 5 an hour. */
  consumeOtpQuota(userId: string): Promise<boolean>;
  sendOtp(phoneE164: string, otp: string): Promise<void>;
}

interface HookPayload {
  user: { id: string; phone?: string };
  /** `phone` is where Auth wants the code to go. */
  sms: { otp: string; phone?: string };
}

const e164 = (phone: string | undefined) => (phone ? `+${phone.replace(/^\+/, "")}` : "");

// Auth expects this shape for hook errors and passes the message to the client.
const hookError = (status: number, message: string) =>
  json({ error: { http_code: status, message } }, status);

export async function handleSendSms(req: Request, deps: SendSmsDeps): Promise<Response> {
  const raw = await req.text();
  let payload: HookPayload;
  try {
    const webhook = new Webhook(deps.hookSecret.replace(/^v1,whsec_/, ""));
    payload = webhook.verify(raw, Object.fromEntries(req.headers)) as HookPayload;
  } catch {
    return hookError(401, "bad_signature");
  }

  const userId = payload.user?.id;
  const otp = payload.sms?.otp;
  const current = e164(payload.user?.phone);
  const phone = e164(payload.sms?.phone) || current;
  if (!userId || !otp || !phone) return hookError(400, "invalid_payload");
  // The two differ only for a number change, which v1 doesn't offer (a database
  // trigger refuses it too). Refusing here means no SMS is paid for.
  if (current && phone !== current) {
    return hookError(403, "Contact support to change your phone number.");
  }
  if (!/^\+91[6-9]\d{9}$/.test(phone)) {
    // The launch cities are in India; this also stops SMS-pumping to costly numbers.
    return hookError(422, "Enter an Indian mobile number.");
  }

  try {
    if (await deps.isPhoneBlocked(phone)) {
      return hookError(403, "This number can't be used to sign up right now.");
    }
    if (!(await deps.consumeOtpQuota(userId))) {
      return hookError(429, "Too many codes requested. Try again in an hour.");
    }
    await deps.sendOtp(phone, otp);
  } catch (error) {
    console.error("sms_failed", error instanceof Error ? error.message : "unknown");
    return hookError(500, "sms_failed");
  }
  return json({});
}
