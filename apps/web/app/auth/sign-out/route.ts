import { createClient } from "@/lib/supabase/server";

export async function POST() {
  const supabase = await createClient();
  await supabase.auth.signOut();
  // Relative, so it stays on whichever host name the person used.
  return new Response(null, { status: 303, headers: { location: "/login" } });
}
