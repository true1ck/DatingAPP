"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export async function decideProfile(formData: FormData) {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const userId = String(formData.get("user_id"));
  // The database checks the role again and writes the audit log.
  const { error } = await supabase.rpc("admin_review_profile", {
    user_id: userId,
    decision: String(formData.get("decision")),
    reason: String(formData.get("reason") ?? ""),
  });
  if (error) {
    // Stay on this person, so the reviewer can put it right.
    const query = new URLSearchParams({ id: userId, error: rpcCode(error) });
    redirect(`/admin/review?${query}`);
  }
  revalidatePath("/admin/review");
  redirect("/admin/review");
}
