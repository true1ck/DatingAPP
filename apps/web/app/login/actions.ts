"use server";

import { redirect } from "next/navigation";
import { siteUrl } from "@/lib/env";
import { createClient } from "@/lib/supabase/server";

export async function sendMagicLink(formData: FormData) {
  const email = String(formData.get("email") ?? "").trim();
  if (!email) redirect("/login?status=missing");

  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithOtp({
    email,
    // Partner users and staff are invited; signing in never creates an account.
    options: { shouldCreateUser: false, emailRedirectTo: `${siteUrl()}/auth/callback` },
  });
  if (error) console.warn("magic link not sent", { code: error.code, status: error.status });

  // The same answer either way, so this page can't be used to discover accounts.
  redirect("/login?status=sent");
}
