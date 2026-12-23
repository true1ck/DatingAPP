// The people waiting for a video call, read with the signed-in staff member's token.
import type { QueueCheck } from "@/lib/admin/verification";
import { createClient } from "@/lib/supabase/server";

/** Longest waiting first; never the staff member's own check. */
export async function getVerificationQueue() {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_verification_queue");
  return { checks: (data ?? []) as unknown as QueueCheck[], error };
}
