"use server";

import { FunctionsHttpError } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import {
  BULK_APPROVE_SCORE,
  matchError,
  notStarted,
  notWritten,
  runRequest,
} from "@/lib/admin/matches";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

// Every RPC and the engine-trigger function check the role again.

function text(formData: FormData, name: string): string {
  return String(formData.get(name) ?? "");
}

/** What was typed in a note, so that an emptied one is sent as empty. */
function note(formData: FormData, name: string): string | undefined {
  return formData.has(name) ? text(formData, name) : undefined;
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

async function triggerEngine(
  body: Record<string, unknown>,
): Promise<{ failed: string } | { failed: null; answer: unknown }> {
  const supabase = await createClient();
  const { data, error } = await supabase.functions.invoke("engine-trigger", { body });
  if (!error) return { failed: null, answer: data };
  if (error instanceof FunctionsHttpError) {
    const reply = await (error.context as Response).json().catch(() => null);
    if (typeof reply?.error?.code === "string") return { failed: reply.error.code };
  }
  return { failed: "engine_unavailable" };
}

/** A decision on one pair. What was typed stays in the boxes if it is refused. */
export async function pairAction(_: FormState, formData: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const action = text(formData, "action");
  if (action === "rewrite") {
    const run = await triggerEngine({ kind: "notes", intro_ids: [text(formData, "intro_id")] });
    if (run.failed !== null) return { error: matchError(run.failed)! };
    const why = notWritten(run.answer);
    if (why) return { error: matchError(why)! };
    back(formData, { notice: "rewritten" });
  }
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_pair_action", {
    intro_id: text(formData, "intro_id"),
    action,
    note_for_a: note(formData, "note_for_a"),
    note_for_b: note(formData, "note_for_b"),
  });
  if (error) return { error: matchError(rpcCode(error))! };
  back(formData, action === "edit_note" ? { notice: "saved" } : {});
}

export async function swapPair(formData: FormData) {
  await requireStaff(reviewerRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_pair_action", {
    intro_id: text(formData, "intro_id"),
    action: "swap",
    swap_with: text(formData, "swap_with"),
    keep_id: text(formData, "keep_id"),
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

export async function startRun(formData: FormData) {
  await requireStaff(reviewerRoles);
  const kind = text(formData, "kind");
  const city = text(formData, "city");
  // A week is run once. Say so, and show the run, instead of "started".
  if (kind === "weekly") {
    const supabase = await createClient();
    const week = await supabase.rpc("admin_week_run", { city_code: city });
    if (week.error) back(formData, { error: rpcCode(week.error) });
    const { run_id: made } = week.data as { run_id: string | null };
    if (made) {
      formData.set("run", made);
      formData.delete("page");
      const found = await supabase.from("match_runs").select("status").eq("id", made).maybeSingle();
      back(formData, { error: found.data?.status === "running" ? "busy" : "already_run" });
    }
  }
  const run = await triggerEngine(runRequest(kind, city));
  // The new run is the newest one, so don't stay on the one that was open.
  formData.delete("run");
  formData.delete("page");
  if (run.failed !== null) back(formData, { error: run.failed });
  const why = notStarted(run.answer);
  back(formData, why ? { error: why } : { notice: "started" });
}
