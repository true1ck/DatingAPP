"use server";

// Codes a host hands out (`partner_code_create`, docs/api.md section 10).

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { requirePartner } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { codeError, codeFromForm } from "@/lib/partner/codes";
import { createClient } from "@/lib/supabase/server";

async function create(args: { code?: string; event_id?: string; max_uses?: number }) {
  const supabase = await createClient();
  const { error } = await supabase.rpc("partner_code_create", args);
  return error ? codeError(rpcCode(error))! : null;
}

export async function createCode(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const { code, event_id, max_uses, wrong } = codeFromForm(data);
  if (wrong.length > 0 || (event_id && !isUuid(event_id))) {
    return { error: codeError("invalid_code")!, fields: wrong };
  }
  const problem = await create({
    ...(code ? { code } : {}),
    ...(event_id ? { event_id } : {}),
    ...(max_uses ? { max_uses } : {}),
  });
  if (problem) return { error: problem, fields: ["code"] };
  revalidatePath("/partner", "layout");
  redirect("/partner/codes?done=code");
}

/** The host's own link, for someone who has none yet. */
export async function makeReferralCode(): Promise<FormState> {
  await requirePartner();
  const problem = await create({});
  if (problem) return { error: problem };
  revalidatePath("/partner", "layout");
  redirect("/partner");
}

export async function makeEventCode(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const id = String(data.get("event_id") ?? "");
  if (!isUuid(id)) return { error: codeError("invalid_code")! };
  const problem = await create({ event_id: id });
  if (problem) return { error: problem };
  revalidatePath("/partner", "layout");
  redirect(`/partner/events/${id}?done=code`);
}
