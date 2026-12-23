"use server";

import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

// Only e-mail links. Auth's other link types also accept the hash of a phone number and SMS
// code, which would let someone guess codes here and get round the lock on wrong codes.
const types = ["magiclink"] as const;

export async function confirmLink(formData: FormData) {
  const token = String(formData.get("token_hash") ?? "");
  const type = types.find((t) => t === formData.get("type"));
  if (token && type) {
    const supabase = await createClient();
    const { error } = await supabase.auth.verifyOtp({ token_hash: token, type });
    if (!error) redirect("/home");
  }
  redirect("/login?status=failed");
}
