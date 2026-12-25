"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { functionCode, inviteFix, type InviteState } from "@/lib/admin/invite";
import { staffError } from "@/lib/admin/staff";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { ownerOnly, type StaffRole } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

export async function inviteStaff(_: InviteState, data: FormData): Promise<InviteState> {
  await requireStaff(ownerOnly);
  const email = field(data, "email");
  const supabase = await createClient();
  const { data: answer, error } = await supabase.functions.invoke<{ link?: string }>(
    "admin-invite-user",
    { body: { email, kind: "staff", role: field(data, "role") } },
  );
  if (error) {
    const code = await functionCode(error);
    return { error: staffError(code)!, fix: inviteFix(code) };
  }
  revalidatePath("/admin/staff");
  return { invited: { email, link: answer?.link ?? null } };
}

export async function revokeRole(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_staff_revoke", {
    user_id: field(data, "user_id"),
    role: field(data, "role") as StaffRole,
  });
  if (error) return { error: staffError(rpcCode(error))! };
  revalidatePath("/admin/staff");
  redirect("/admin/staff?done=removed");
}

/** For a colleague whose phone is lost. The database refuses your own. */
export async function resetAuthenticator(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_staff_mfa_reset", {
    user_id: field(data, "user_id"),
  });
  if (error) return { error: staffError(rpcCode(error))! };
  revalidatePath("/admin/staff");
  redirect("/admin/staff?done=mfa_reset");
}

/** The quarterly look at who can get in, recorded. */
export async function recordReview(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_access_reviewed", { note: field(data, "note") });
  if (error) return { error: staffError(rpcCode(error))! };
  revalidatePath("/admin/staff");
  redirect("/admin/staff?done=reviewed");
}
