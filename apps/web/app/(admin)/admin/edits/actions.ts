"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { editError } from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

/** A decision on one queued item. A refusal is shown on the item itself. */
export async function moderate(_: FormState, formData: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_moderate", {
    queue_id: String(formData.get("queue_id")),
    decision: String(formData.get("decision")),
    reason: String(formData.get("reason") ?? ""),
  });
  if (error) {
    const code = rpcCode(error);
    return { error: editError(code)!, fields: code === "reason_required" ? ["reason"] : undefined };
  }
  revalidatePath("/admin/edits");
  redirect("/admin/edits");
}

/** For what approving or refusing can't put right: the safety team decides about the person. */
export async function queuedToSafety(_: FormState, formData: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_moderate_to_safety", {
    queue_id: String(formData.get("queue_id")),
    category: String(formData.get("category") ?? ""),
    note: String(formData.get("note") ?? ""),
  });
  if (error) {
    const code = rpcCode(error);
    return code === "reason_required"
      ? { error: "Say what you saw, in 5 to 500 characters.", fields: ["note"] }
      : { error: editError(code)! };
  }
  revalidatePath("/admin/edits");
  redirect("/admin/edits?sent=1");
}
