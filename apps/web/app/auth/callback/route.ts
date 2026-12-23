import { redirect } from "next/navigation";
import type { NextRequest } from "next/server";
import { createClient } from "@/lib/supabase/server";

// No caller-supplied redirect target: /home sends each role to its own area.
export async function GET(request: NextRequest) {
  const params = request.nextUrl.searchParams;
  const code = params.get("code");
  if (code) {
    const supabase = await createClient();
    const { error } = await supabase.auth.exchangeCodeForSession(code);
    if (!error) redirect("/home");
  }
  // A link made for handing over in person, which works on any device.
  const token = params.get("token_hash");
  if (token) {
    const query = new URLSearchParams({
      token_hash: token,
      type: params.get("type") ?? "magiclink",
    });
    redirect(`/auth/confirm?${query}`);
  }
  redirect("/login?status=failed");
}
