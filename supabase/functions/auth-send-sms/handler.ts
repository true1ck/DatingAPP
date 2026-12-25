// Supabase Auth "Send SMS" hook. Auth generates the code; we deliver it.
//
// Whoever asks may not own the number, so nothing here says whether it has an
// account or is blocked: every request is counted and answered the same way,
// and whether a text goes out is all that differs (sms_reserve).
import { Webhook } from "standardwebhooks";
import { INDIAN_MOBILE } from "../_shared/code_requests.ts";
import { json } from "../_shared/http.ts";
import { reportError } from "../_shared/report.ts";

export interface SendSmsDeps {
  /** As configured in Auth: "v1,whsec_<base64>". */
  hookSecret: string;
  /** False when no SMS vendor is set up: then every request fails alike. */
  canSend: boolean;
  isPhoneBlocked(phoneE164: string): Promise<boolean>;
  /**
   * Counts one request against the number (5 an hour), the network address and
   * the day. `send` is false when no text is to go: a blocked number, or one
   * without an account once new numbers have used their part of the day.
   */
  reserve(request: {
    phone: string;
    userId: string;
    ipAddress: string | null;
    blocked: boolean;
  }): Promise<{ id?: string; send?: boolean; refused?: Refusal }>;
  /** How it went, for the failure watch. */
  report(id: string, ok: boolean): Promise<void>;
  sendOtp(phoneE164: string, otp: string): Promise<void>;
  /** Lets work finish after the answer has gone. */
  later(work: Promise<unknown>): void;
}

type Refusal = "too_soon" | "number_limit" | "ip_limit" | "daily_cap";

// For the member. None of these depends on whose number it is.
const REFUSALS: Record<Refusal, [number, string]> = {
  too_soon: [429, "For security purposes, you can only request this after 30 seconds."],
  number_limit: [429, "Too many codes requested. Try again in an hour."],
  ip_limit: [429, "Too many codes requested from this network. Try again later."],
  daily_cap: [503, "Sign-in codes aren't available right now. Try again later."],
};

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
  if (!INDIAN_MOBILE.test(phone)) {
    // This also stops SMS-pumping to costly numbers.
    return hookError(422, "Enter an Indian mobile number.");
  }

  let slot: Awaited<ReturnType<SendSmsDeps["reserve"]>>;
  try {
    if (!deps.canSend) throw new Error("no SMS vendor is configured");
    slot = await deps.reserve({
      phone,
      userId,
      ipAddress: payload.metadata?.ip_address || null,
      blocked: await deps.isPhoneBlocked(phone),
    });
  } catch (error) {
    console.error("sms_failed", error instanceof Error ? error.message : "unknown");
    reportError(error, "auth-send-sms");
    return hookError(500, "sms_failed");
  }
  if (slot.refused || !slot.id) return hookError(...REFUSALS[slot.refused ?? "daily_cap"]);
  // Sent after the answer, so that neither how long it takes nor what the vendor
  // says tells one number from another. A failure reaches staff (sms_result).
  if (slot.send) deps.later(deliver(deps, slot.id, phone, otp));
  return json({});
}

async function deliver(deps: SendSmsDeps, id: string, phone: string, otp: string): Promise<void> {
  let ok = true;
  try {
    await deps.sendOtp(phone, otp);
  } catch (error) {
    console.error("sms_failed", error instanceof Error ? error.message : "unknown");
    reportError(error, "auth-send-sms");
    ok = false;
  }
  // The text has already gone or failed; failing to count it must not change that.
  try {
    await deps.report(id, ok);
  } catch (error) {
    console.error("sms_report_failed", error instanceof Error ? error.message : "unknown");
  }
}
