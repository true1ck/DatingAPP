"use server";

// Codes a host hands out (`partner_code_create`, docs/api.md section 10).

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { requirePartner } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { codeError, codeField, codeFromForm } from "@/lib/partner/codes";
import type { PartnerCode } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

async function create(args: {
  code?: string;
  event_id?: string;
  max_uses?: number;
  label?: string;
}) {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_code_create", args);
  if (!error) return { made: data as unknown as PartnerCode };
  const why = rpcCode(error);
  return { problem: codeError(why)!, field: codeField[why] };
}

export async function createCode(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const { code, event_id, max_uses, label, wrong, problems } = codeFromForm(data);
  if (problems.length === 1) return { error: problems[0]!, fields: wrong };
  if (problems.length > 1) return { error: "Put these right.", problems, fields: wrong };
  if (event_id && !isUuid(event_id)) return { error: codeError("invalid_event")! };
  const { made, problem, field } = await create({
    ...(code ? { code } : {}),
    ...(event_id ? { event_id } : {}),
    ...(max_uses ? { max_uses } : {}),
    ...(label ? { label } : {}),
  });
  if (!made) return { error: problem, fields: field ? [field] : [] };
  revalidatePath("/partner", "layout");
  return { done: `Invite link made: ${made.code}.` };
}

/** Switches one of the host's codes off, or back on. */
export async function setCodeActive(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const supabase = await createClient();
  const { error } = await supabase.rpc("partner_code_set_active", {
    code: String(data.get("code") ?? "").slice(0, 24),
    active: data.get("active") === "yes",
  });
  if (error) return { error: codeError(rpcCode(error))! };
  revalidatePath("/partner", "layout");
  return {};
}

/** The host's own link, for someone who has none yet. */
export async function makeReferralCode(): Promise<FormState> {
  await requirePartner();
  const { problem } = await create({});
  if (problem) return { error: problem };
  revalidatePath("/partner", "layout");
  redirect("/partner");
}

export async function makeEventCode(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const id = String(data.get("event_id") ?? "");
  if (!isUuid(id)) return { error: codeError("invalid_event")! };
  const { problem } = await create({ event_id: id });
  if (problem) return { error: problem };
  revalidatePath("/partner", "layout");
  redirect(`/partner/events/${id}?done=code`);
}
