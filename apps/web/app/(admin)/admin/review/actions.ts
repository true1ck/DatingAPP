"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

export async function decideProfile(formData: FormData) {
  await requireStaff();
  const supabase = await createClient();
  // The database checks the role again and writes the audit log.
  const { error } = await supabase.rpc("admin_review_profile", {
    user_id: String(formData.get("user_id")),
    decision: String(formData.get("decision")),
    reason: String(formData.get("reason") ?? ""),
  });
  if (error) redirect(`/admin/review?error=${encodeURIComponent(error.message)}`);
  revalidatePath("/admin/review");
  redirect("/admin/review");
}
