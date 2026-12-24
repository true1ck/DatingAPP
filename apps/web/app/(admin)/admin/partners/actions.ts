"use server";

// Hosts: their details, vetting and the people who may sign in for them
// (docs/api.md, section 11). Owners only; the database checks again and writes
// the audit log.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { functionCode, type InviteState } from "@/lib/admin/invite";
import {
  partnerError,
  partnerFields,
  partnerInviteError,
  partnerProblems,
  vettingChecks,
} from "@/lib/admin/partners";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import type { AdminPartner, PartnerUser } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

const wrongFields = (fields: string[]): FormState => {
  const { problems, inputs } = partnerProblems(fields);
  return { error: partnerError("invalid_partner")!, problems, fields: inputs };
};

export async function savePartner(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const { fields, wrong } = partnerFields(data);
  if (fields.id && !isUuid(fields.id)) return { error: partnerError("not_found")! };
  if (wrong.length > 0) return wrongFields(wrong);

  const supabase = await createClient();
  const { data: saved, error } = await supabase.rpc("admin_partner_save", { partner: fields });
  if (error) {
    if (error.message !== "invalid_partner") return { error: partnerError(rpcCode(error))! };
    // The hint lists the fields that are wrong.
    const hint: unknown = JSON.parse(error.hint || "[]");
    return wrongFields(Array.isArray(hint) ? hint.map(String) : []);
  }
  const partner = saved as unknown as AdminPartner;
  revalidatePath("/admin/partners", "layout");
  redirect(`/admin/partners/${partner.id}?done=${fields.id ? "saved" : "created"}`);
}

export async function vetPartner(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const id = field(data, "partner_id");
  if (!isUuid(id)) return { error: partnerError("not_found")! };
  const note = field(data, "note");
  if (note.length > 500) {
    return { error: "Keep the note to 500 characters.", fields: ["note"] };
  }

  const supabase = await createClient();
  const { data: saved, error } = await supabase.rpc("admin_partner_vet", {
    partner_id: id,
    checklist: {
      ...Object.fromEntries(vettingChecks.map((c) => [c.key, data.get(c.key) === "on"])),
      ...(note ? { note } : {}),
    },
  });
  if (error) return { error: partnerError(rpcCode(error))! };
  const partner = saved as unknown as AdminPartner;
  revalidatePath("/admin/partners", "layout");
  redirect(`/admin/partners/${id}?done=${partner.vetted_at ? "vetted" : "unvetted"}`);
}

export async function setPartnerActive(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const id = field(data, "partner_id");
  if (!isUuid(id)) return { error: partnerError("not_found")! };
  const on = data.get("active") === "true";

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_partner_save", {
    partner: { id, is_active: on },
  });
  if (error) return { error: partnerError(rpcCode(error))! };
  revalidatePath("/admin/partners", "layout");
  redirect(`/admin/partners/${id}?done=${on ? "on" : "off"}`);
}

export async function invitePartnerUser(_: InviteState, data: FormData): Promise<InviteState> {
  await requireStaff(ownerOnly);
  const email = field(data, "email");
  const id = field(data, "partner_id");
  if (!isUuid(id)) return { error: partnerError("not_found")! };

  const supabase = await createClient();
  const { data: answer, error } = await supabase.functions.invoke<{ link?: string }>(
    "admin-invite-user",
    { body: { email, kind: "partner", partner_id: id } },
  );
  if (error) return { error: partnerInviteError(await functionCode(error))! };

  // The server leaves someone who already has another partner where they were,
  // without saying so: check they are on this one before handing over a link.
  const users = await supabase.rpc("admin_partner_users", { partner_id: id });
  if (users.error) return { error: partnerError(rpcCode(users.error))! };
  const listed = (users.data as unknown as PartnerUser[]).some(
    (user) => user.email.toLowerCase() === email.toLowerCase(),
  );
  if (!listed) return { error: partnerInviteError("other_partner")! };

  revalidatePath("/admin/partners", "layout");
  return { invited: { email, link: answer?.link ?? null } };
}

/** A new sign-in link for someone who is already on this partner. */
export async function resendPartnerLink(_: InviteState, data: FormData): Promise<InviteState> {
  await requireStaff(ownerOnly);
  const id = field(data, "partner_id");
  const userId = field(data, "user_id");
  if (!isUuid(id) || !isUuid(userId)) return { error: partnerError("not_found")! };

  const supabase = await createClient();
  // The address comes from the database, not from the page.
  const users = await supabase.rpc("admin_partner_users", { partner_id: id });
  if (users.error) return { error: partnerError(rpcCode(users.error))! };
  const user = (users.data as unknown as PartnerUser[]).find((u) => u.user_id === userId);
  if (!user) return { error: "They no longer have access. Invite them again." };

  const { data: answer, error } = await supabase.functions.invoke<{ link?: string }>(
    "admin-invite-user",
    { body: { email: user.email, kind: "partner", partner_id: id, resend: true } },
  );
  if (error) return { error: partnerInviteError(await functionCode(error))! };
  return { invited: { email: user.email, link: answer?.link ?? null } };
}

export async function removePartnerUser(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const id = field(data, "partner_id");
  const userId = field(data, "user_id");
  if (!isUuid(id) || !isUuid(userId)) return { error: partnerError("not_found")! };

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_partner_user_remove", { user_id: userId });
  if (error) return { error: partnerError(rpcCode(error))! };
  revalidatePath("/admin/partners", "layout");
  redirect(`/admin/partners/${id}?done=removed`);
}
