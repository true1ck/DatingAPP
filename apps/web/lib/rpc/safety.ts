// The safety queue, read with the signed-in staff member's token.
import { cache } from "react";
import type { SafetyItem } from "@/lib/admin/safety";
import { createClient } from "@/lib/supabase/server";

/** Once per request: the page title carries the count. */
export const getSafetyQueue = cache(async () => {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_safety_queue");
  return { items: (data ?? []) as unknown as SafetyItem[], error };
});
