// A person found to be under age: the number is refused for 90 days (as a
// hash) and the account closed, then erased with its files as any account is.
// While a safety case about it is open, or a date of theirs is under way, it is
// only closed; hard-delete erases it once that is over. Safe to repeat.
import type { SupabaseClient } from "@supabase/supabase-js";
import { hmacHex } from "./crypto.ts";
import { fromPostgres } from "./db.ts";
import { requireEnv } from "./env.ts";
import { removeMemberFiles } from "./files.ts";

export async function eraseUnderage(db: SupabaseClient, userId: string): Promise<void> {
  const details = await db.from("private_details").select("phone_e164")
    .eq("user_id", userId).maybeSingle();
  if (details.error) throw new Error(details.error.message);
  const closed = await db.rpc("record_underage", {
    p_user_id: userId,
    // The same hash auth-send-sms looks up before sending a code.
    p_phone_hash: details.data
      ? await hmacHex(requireEnv("PHONE_HASH_SECRET"), details.data.phone_e164)
      : null,
  });
  if (closed.error) throw fromPostgres(closed.error);
  if (closed.data !== true) {
    // Held: nothing of it is touched, and they can't sign in to it.
    const { error } = await db.auth.admin.updateUserById(userId, { ban_duration: "876000h" });
    if (error && error.status !== 404) throw new Error(error.message);
    return;
  }
  await removeMemberFiles(db, userId);
  const erased = await db.rpc("erase_member", { p_user_id: userId });
  if (erased.error) throw fromPostgres(erased.error);
  // No profile to erase: a sign-in left on its own.
  if (erased.data !== true) {
    const { error } = await db.auth.admin.deleteUser(userId);
    if (error && error.status !== 404) throw new Error(error.message);
  }
}
