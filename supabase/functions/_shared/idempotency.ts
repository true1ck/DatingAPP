import type { SupabaseClient } from "@supabase/supabase-js";
import { AppError } from "./http.ts";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Replays the stored response when the same member repeats a request with the
 * same Idempotency-Key. Keys are kept for 24 hours.
 */
export async function withIdempotency(
  db: SupabaseClient,
  req: Request,
  userId: string,
  endpoint: string,
  run: () => Promise<Record<string, unknown>>,
): Promise<Record<string, unknown>> {
  const key = req.headers.get("idempotency-key");
  if (!key) return await run();
  if (!uuid.test(key)) throw new AppError("invalid_request", "Idempotency-Key must be a UUID.");

  const stored = await db.from("idempotency_keys").select("response")
    .match({ user_id: userId, endpoint, key }).maybeSingle();
  if (stored.error) throw new Error(stored.error.message);
  if (stored.data) return stored.data.response;

  const response = await run();
  const saved = await db.from("idempotency_keys")
    .upsert({ user_id: userId, endpoint, key, response }, { ignoreDuplicates: true });
  if (saved.error) console.error("idempotency_not_saved", saved.error.message);
  return response;
}
