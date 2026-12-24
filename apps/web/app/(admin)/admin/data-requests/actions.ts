"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { supportError } from "@/lib/admin/support";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

/** Brings a member's erasure forward to tonight. Also used from their page. */
export async function eraseMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const id = String(data.get("user_id") ?? "");
  if (!isUuid(id)) return { error: supportError("not_found")! };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_erase_member", {
    user_id: id,
    reason: String(data.get("note") ?? "").trim(),
  });
  if (error) return { error: supportError(rpcCode(error))! };
  revalidatePath("/admin/data-requests");
  redirect("/admin/data-requests?done=erasure");
}
