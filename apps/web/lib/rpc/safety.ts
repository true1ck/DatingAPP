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

/** Report and incident id to the address of whoever has it. */
export async function getSafetyHolders(): Promise<Record<string, string>> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_safety_holders");
  if (error) throw new Error(`admin_safety_holders failed: ${error.code}`);
  return data as Record<string, string>;
}
