// Razorpay tells us what happened to money. Believed only with its signature
// over the exact body, stored before it is acted on, and answered 200 once
// stored so that it isn't sent for ever.
import { hmacHex, safeEqual } from "../_shared/crypto.ts";
import { AppError, json } from "../_shared/http.ts";
import { keptFields } from "../_shared/razorpay.ts";

export interface WebhookDeps {
  /** RAZORPAY_WEBHOOK_SECRET. */
  secret: string | undefined;
  /** Stores the event and applies it; returns what came of it. */
  record(eventId: string, event: Record<string, unknown>): Promise<string>;
}

const sha256 = async (text: string) =>
  Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))),
    (b) => b.toString(16).padStart(2, "0"),
  ).join("");

// The event without the payer's address, phone and card or UPI details.
function withoutPersonalData(event: Record<string, unknown>): Record<string, unknown> {
  const payload = (event.payload ?? {}) as Record<string, { entity?: unknown }>;
  return {
    entity: event.entity,
    event: event.event,
    created_at: event.created_at,
    payload: Object.fromEntries(
      ["payment", "refund"]
        .filter((name) => payload[name]?.entity)
        .map((name) => [name, { entity: keptFields(payload[name].entity) }]),
    ),
  };
}

/**
 * For an outside uptime monitor (GET): the function answers and can check a
 * signature. It says nothing else.
 */
export function webhookReady(secret: string | undefined): Response {
  return json({ ok: Boolean(secret) }, secret ? 200 : 503);
}

export async function handleRazorpayWebhook(req: Request, deps: WebhookDeps): Promise<Response> {
  if (!deps.secret) {
    throw new AppError("payments_unavailable", "Payments are not set up.", 503, true);
  }
  const raw = await req.text();
  if (raw.length > 100_000) throw new AppError("invalid_request", "Too large.", 413);
  const signature = req.headers.get("x-razorpay-signature") ?? "";
  if (!safeEqual(signature, await hmacHex(deps.secret, raw))) {
    throw new AppError("not_allowed", "Bad signature.", 401);
  }
  let event: unknown;
  try {
    event = JSON.parse(raw);
  } catch {
    event = null;
  }
  if (!event || typeof event !== "object" || Array.isArray(event)) {
    throw new AppError("invalid_request", "That request couldn't be read.");
  }
  // Without an id of theirs, the same body is the same event.
  const id = req.headers.get("x-razorpay-event-id")?.slice(0, 200) ||
    `sha256:${await sha256(raw)}`;
  // A failure to store throws, so Razorpay sends it again.
  const result = await deps.record(id, withoutPersonalData(event as Record<string, unknown>));
  return json({ ok: true, result });
}
