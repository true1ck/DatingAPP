"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

export async function moderate(formData: FormData) {
  await requireStaff();
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_moderate", {
    queue_id: String(formData.get("queue_id")),
    decision: String(formData.get("decision")),
    reason: String(formData.get("reason") ?? ""),
  });
  if (error) redirect(`/admin/edits?error=${encodeURIComponent(error.message)}`);
  revalidatePath("/admin/edits");
  redirect("/admin/edits");
}
