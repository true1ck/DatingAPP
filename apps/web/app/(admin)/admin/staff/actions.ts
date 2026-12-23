"use server";

import { FunctionsHttpError } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { staffError } from "@/lib/admin/staff";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { ownerOnly, type StaffRole } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export type InviteState = {
  error?: string;
  /** `link` is set when no mail could be sent: it is shown once and not kept. */
  invited?: { email: string; link: string | null };
};

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

/** The code in a function's `{error: {code}}` answer. */
async function functionCode(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    const body = await (error.context as Response).json().catch(() => null);
    if (typeof body?.error?.code === "string") return body.error.code;
  }
  console.error("admin-invite-user failed", {
    message: error instanceof Error ? error.message : "",
  });
  return "server";
}

export async function inviteStaff(_: InviteState, data: FormData): Promise<InviteState> {
  await requireStaff(ownerOnly);
  const email = field(data, "email");
  const supabase = await createClient();
  const { data: answer, error } = await supabase.functions.invoke<{ link?: string }>(
    "admin-invite-user",
    { body: { email, kind: "staff", role: field(data, "role") } },
  );
  if (error) return { error: staffError(await functionCode(error))! };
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
