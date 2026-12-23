// A person found to be under age: the number is refused for 90 days (as a
// hash), then the account and its files are removed. Safe to repeat.
import type { SupabaseClient } from "@supabase/supabase-js";
import { hmacHex } from "./crypto.ts";
import { fromPostgres } from "./db.ts";
import { requireEnv } from "./env.ts";

async function removeFolder(db: SupabaseClient, bucket: string, folder: string): Promise<void> {
  const { data, error } = await db.storage.from(bucket).list(folder, { limit: 1000 });
  if (error) throw new Error(error.message);
  const files = (data ?? []).filter((f) => f.id).map((f) => `${folder}/${f.name}`);
  if (files.length === 0) return;
  const removed = await db.storage.from(bucket).remove(files);
  if (removed.error) throw new Error(removed.error.message);
}

export async function eraseUnderage(db: SupabaseClient, userId: string): Promise<void> {
  const details = await db.from("private_details").select("phone_e164")
    .eq("user_id", userId).maybeSingle();
  if (details.error) throw new Error(details.error.message);
  if (details.data) {
    // The same hash auth-send-sms looks up before sending a code.
    const { error } = await db.rpc("record_underage", {
      p_user_id: userId,
      p_phone_hash: await hmacHex(requireEnv("PHONE_HASH_SECRET"), details.data.phone_e164),
    });
    if (error) throw fromPostgres(error);
  }
  await removeFolder(db, "photos", userId);
  await removeFolder(db, "photos", `${userId}/checked`);
  await removeFolder(db, "selfies", userId);
  const { error } = await db.auth.admin.deleteUser(userId);
  if (error && error.status !== 404) throw new Error(error.message);
}
