"use server";

import { FunctionsHttpError } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { BULK_APPROVE_SCORE, runRequest } from "@/lib/admin/matches";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

// Every RPC and the engine-trigger function check the role again.

function text(formData: FormData, name: string): string {
  return String(formData.get(name) ?? "");
}

/** Back to the same city, run and page, with what happened. */
function back(formData: FormData, result: Record<string, string> = {}): never {
  const query = new URLSearchParams();
  for (const name of ["city", "run", "page"]) {
    const value = text(formData, name);
    if (value) query.set(name, value);
  }
  for (const [name, value] of Object.entries(result)) query.set(name, value);
  revalidatePath("/admin/matches");
  redirect(`/admin/matches?${query}`);
}

export async function pairAction(formData: FormData) {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_pair_action", {
    intro_id: text(formData, "intro_id"),
    action: text(formData, "action"),
    swap_with: text(formData, "swap_with") || undefined,
    keep_id: text(formData, "keep_id") || undefined,
    note_for_a: text(formData, "note_for_a") || undefined,
    note_for_b: text(formData, "note_for_b") || undefined,
  });
  back(formData, error ? { error: rpcCode(error) } : {});
}

export async function approveAll(formData: FormData) {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_approve_all", {
    run_id: text(formData, "run"),
    min_score: BULK_APPROVE_SCORE,
  });
  if (error) back(formData, { error: rpcCode(error) });
  const { approved } = data as { approved: number };
  back(formData, { notice: "approved", n: String(approved) });
}

export async function sendNow(formData: FormData) {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_send_drop", { run_id: text(formData, "run") });
  if (error) back(formData, { error: rpcCode(error) });
  const { members } = data as { members: number };
  back(formData, { notice: "sent", n: String(members) });
}

async function triggerEngine(body: Record<string, unknown>): Promise<string | null> {
  const supabase = await createClient();
  const { error } = await supabase.functions.invoke("engine-trigger", { body });
  if (!error) return null;
  if (error instanceof FunctionsHttpError) {
    const reply = await (error.context as Response).json().catch(() => null);
    if (typeof reply?.error?.code === "string") return reply.error.code;
  }
  return "engine_unavailable";
}

export async function startRun(formData: FormData) {
  await requireStaff(reviewerRoles);
  const failed = await triggerEngine(runRequest(text(formData, "kind"), text(formData, "city")));
  // The new run is the newest one, so don't stay on the one that was open.
  formData.delete("run");
  formData.delete("page");
  back(formData, failed ? { error: failed } : { notice: "started" });
}

export async function rewriteNotes(formData: FormData) {
  await requireStaff(reviewerRoles);
  const failed = await triggerEngine({ kind: "notes", intro_ids: [text(formData, "intro_id")] });
  back(formData, failed ? { error: failed } : { notice: "rewritten" });
}
