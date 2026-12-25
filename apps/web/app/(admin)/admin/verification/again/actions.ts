"use server";

// The answer to a later selfie. Checks the role here; the database checks it
// again and writes the audit log.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { selfieError } from "@/lib/admin/trust";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

async function decide(data: FormData, passed: boolean): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = String(data.get("check_id") ?? "");
  if (!isUuid(id)) return { error: selfieError("not_pending")! };
  const note = String(data.get("note") ?? "").trim();
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_decide_selfie_check", {
    check_id: id,
    passed,
    ...(note ? { note } : {}),
  });
  if (error) return { error: selfieError(rpcCode(error))! };
  revalidatePath("/admin/verification");
  redirect(`/admin/verification?done=${passed ? "accepted" : "refused"}`);
}

export async function acceptSelfie(_: FormState, data: FormData): Promise<FormState> {
  return decide(data, true);
}

export async function refuseSelfie(_: FormState, data: FormData): Promise<FormState> {
  return decide(data, false);
}
