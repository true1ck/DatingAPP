// A member's own files. Their folder is their account id in each bucket.
import type { SupabaseClient } from "@supabase/supabase-js";

/** Removes every file directly in `folder`, a page at a time. */
export async function removeFolder(
  db: SupabaseClient,
  bucket: string,
  folder: string,
): Promise<void> {
  for (let page = 0; page < 20; page++) {
    const { data, error } = await db.storage.from(bucket).list(folder, { limit: 1000 });
    if (error) throw new Error(error.message);
    // Sub-folders are listed without an id; callers name them.
    const files = (data ?? []).filter((f) => f.id).map((f) => `${folder}/${f.name}`);
    if (files.length === 0) return;
    const removed = await db.storage.from(bucket).remove(files);
    if (removed.error) throw new Error(removed.error.message);
  }
  throw new Error(`${bucket} holds more files than expected`);
}

/** Everything a member ever stored. Safe to repeat. */
export async function removeMemberFiles(db: SupabaseClient, userId: string): Promise<void> {
  await removeFolder(db, "photos", userId);
  await removeFolder(db, "photos", `${userId}/checked`);
  await removeFolder(db, "selfies", userId);
  await removeFolder(db, "exports", userId);
}
