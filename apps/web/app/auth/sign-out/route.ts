import { createClient } from "@/lib/supabase/server";

export async function POST() {
  const supabase = await createClient();
  // This browser only. The default ends every session the account has, which
  // would sign out the phone at the door when the laptop is closed.
  await supabase.auth.signOut({ scope: "local" });
  // Relative, so it stays on whichever host name the person used.
  return new Response(null, { status: 303, headers: { location: "/login" } });
}
