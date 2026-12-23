// Daily: removes verification selfies 30 days after the check, uploads that never
// became a profile photo, copies of a member's data after 7 days, and event
// pictures that were replaced.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint, json } from "../_shared/http.ts";

const db = serviceClient();

async function purgeSelfies(): Promise<number> {
  const due = await db.rpc("selfies_due_for_deletion", { p_limit: 500 });
  if (due.error) throw fromPostgres(due.error);
  const rows: { verification_id: string; user_id: string }[] = due.data ?? [];
  if (rows.length === 0) return 0;

  // Removing a file that was never stored is not an error.
  const removed = await db.storage.from("selfies")
    .remove(rows.map((r) => `${r.user_id}/${r.verification_id}.jpg`));
  if (removed.error) throw new Error(removed.error.message);
  const marked = await db.rpc("mark_selfies_deleted", {
    p_ids: rows.map((r) => r.verification_id),
  });
  if (marked.error) throw fromPostgres(marked.error);
  return rows.length;
}

async function purgeUploads(): Promise<number> {
  const due = await db.rpc("orphan_photo_uploads", { p_limit: 500 });
  if (due.error) throw fromPostgres(due.error);
  const paths: string[] = due.data ?? [];
  if (paths.length === 0) return 0;

  const removed = await db.storage.from("photos").remove(paths);
  if (removed.error) throw new Error(removed.error.message);
  return paths.length;
}

async function purgeExports(): Promise<number> {
  const due = await db.rpc("exports_due_for_deletion", { p_limit: 500 });
  if (due.error) throw fromPostgres(due.error);
  const rows: { request_id: string; file_path: string }[] = due.data ?? [];
  if (rows.length === 0) return 0;

  const removed = await db.storage.from("exports").remove(rows.map((r) => r.file_path));
  if (removed.error) throw new Error(removed.error.message);
  const marked = await db.rpc("mark_exports_deleted", { p_ids: rows.map((r) => r.request_id) });
  if (marked.error) throw fromPostgres(marked.error);
  return rows.length;
}

async function purgeEventAssets(): Promise<number> {
  const due = await db.rpc("orphan_event_assets", { p_limit: 500 });
  if (due.error) throw fromPostgres(due.error);
  const paths: string[] = due.data ?? [];
  if (paths.length === 0) return 0;

  const removed = await db.storage.from("event-assets").remove(paths);
  if (removed.error) throw new Error(removed.error.message);
  return paths.length;
}

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "purge-files");
  return json({
    selfies_deleted: await purgeSelfies(),
    uploads_deleted: await purgeUploads(),
    exports_deleted: await purgeExports(),
    event_assets_deleted: await purgeEventAssets(),
  });
}));
