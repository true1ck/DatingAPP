"use server";

// The result of a video call. Checks the role here; the database checks it
// again and writes the audit log.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import {
  indianDate,
  readFail,
  readPass,
  verificationError,
  type Read,
} from "@/lib/admin/verification";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

type Reader = (data: FormData, today: string, minAge: number) => Read;

/** The age the database holds people to. */
async function minJoinAge(supabase: Awaited<ReturnType<typeof createClient>>): Promise<number> {
  const { data, error } = await supabase.rpc("get_public_config");
  if (error) throw new Error(`get_public_config failed: ${error.code}`);
  return (data as { min_join_age: number }).min_join_age;
}

async function decide(read: Reader, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = String(data.get("verification_id") ?? "");
  if (!isUuid(id)) return { error: verificationError("not_pending")! };
  const supabase = await createClient();
  const answer = read(data, indianDate(), await minJoinAge(supabase));
  if (!answer.ok) {
    return { error: verificationError(answer.code, answer.age)!, fields: [answer.field] };
  }
  const result = await supabase.rpc("admin_verify_member", { verification_id: id, ...answer.args });
  if (result.error) return { error: verificationError(rpcCode(result.error))! };
  const { status, state } = result.data as { status: string; state: string };
  revalidatePath("/admin/verification");
  redirect(
    `/admin/verification?done=${state === "removed" ? "removed" : status === "passed" ? "passed" : "failed"}`,
  );
}

export async function passCheck(_: FormState, data: FormData): Promise<FormState> {
  return decide(readPass, data);
}

export async function failCheck(_: FormState, data: FormData): Promise<FormState> {
  return decide(readFail, data);
}

/** Says who is calling, so that nobody gets two video calls from two strangers. */
export async function claimCheck(data: FormData) {
  await requireStaff(safetyRoles);
  const id = String(data.get("verification_id") ?? "");
  if (!isUuid(id)) redirect("/admin/verification");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_claim", {
    kind: "verification",
    item_id: id,
    take_over: data.get("take_over") === "yes",
  });
  revalidatePath("/admin/verification");
  const query = new URLSearchParams(error ? { error: rpcCode(error) } : { done: "claimed" });
  redirect(`/admin/verification/${id}?${query}`);
}

/** A call nobody answered. It isn't one of their tries. */
export async function missedCall(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = String(data.get("verification_id") ?? "");
  if (!isUuid(id)) return { error: verificationError("not_pending")! };
  const note = String(data.get("note") ?? "").trim();
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_verification_missed", {
    verification_id: id,
    ...(note ? { note } : {}),
  });
  if (error) return { error: verificationError(rpcCode(error))! };
  revalidatePath("/admin/verification");
  redirect(`/admin/verification/${id}?done=missed`);
}
