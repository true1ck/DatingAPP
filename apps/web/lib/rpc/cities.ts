import type { CityRow } from "@/lib/admin/cities";
import { createClient } from "@/lib/supabase/server";

/** Every city, for saying one by name. An empty list shows the codes instead. */
export async function getCities(): Promise<CityRow[]> {
  const supabase = await createClient();
  const { data } = await supabase.from("cities").select("code, name");
  return data ?? [];
}
