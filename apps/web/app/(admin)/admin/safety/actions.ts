"use server";

// Decisions on reports and incidents (docs/api.md, section 11).

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { safetyError } from "@/lib/admin/safety";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

const uuidField = (data: FormData, name: string) => {
  const value = field(data, name);
  return isUuid(value) ? value : "";
};

export async function claimReport(data: FormData) {
  await requireStaff(safetyRoles);
  const id = uuidField(data, "report_id");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_report_action", { report_id: id, action: "claim" });
  const path = `/admin/safety/${id}`;
  if (error) redirect(`${path}?error=${encodeURIComponent(rpcCode(error))}`);
  revalidatePath(path);
  redirect(`${path}?done=claim`);
}

/** A note, a new priority or "waiting": the report stays open. */
export async function updateReport(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = uuidField(data, "report_id");
  const priority = field(data, "priority");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_report_update", {
    report_id: id,
    note: field(data, "note") || undefined,
    priority: priority === "p0" || priority === "p1" || priority === "p2" ? priority : undefined,
    waiting: data.get("waiting") === "yes",
  });
  if (error) {
    const code = rpcCode(error);
    return {
      error:
        code === "note_required"
          ? "Say why the priority changes, in at least 5 characters."
          : safetyError(code)!,
    };
  }
  const path = `/admin/safety/${id}`;
  revalidatePath(path);
  redirect(`${path}?done=noted`);
}

export async function reportAction(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = uuidField(data, "report_id");
  const action = field(data, "action");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_report_action", {
    report_id: id,
    action,
    note: field(data, "note"),
  });
  if (error) return { error: safetyError(rpcCode(error))! };
  const path = `/admin/safety/${id}`;
  revalidatePath(path);
  redirect(`${path}?done=${encodeURIComponent(action)}`);
}

export async function resolveCheckin(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_checkin_resolve", {
    checkin_id: uuidField(data, "checkin_id"),
    outcome: field(data, "outcome"),
    note: field(data, "note"),
  });
  if (error) return { error: safetyError(rpcCode(error))! };
  revalidatePath("/admin/safety");
  redirect("/admin/safety?done=checkin_closed");
}

/** Takes a check-in on, which also stops its repeat alerts. */
export async function claimIncident(data: FormData) {
  await requireStaff(safetyRoles);
  const checkin = uuidField(data, "checkin_id");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_checkin_claim", {
    checkin_id: checkin,
    take_over: data.get("take_over") === "yes",
  });
  const path = `/admin/safety/checkin/${checkin}`;
  if (error) redirect(`${path}?error=${encodeURIComponent(rpcCode(error))}`);
  revalidatePath(path);
  redirect(`${path}?done=taken`);
}

export async function decideNoShow(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = uuidField(data, "report_id");
  const decision = field(data, "decision") === "lift" ? "lift" : "uphold";
  const supabase = await createClient();
  const { data: decided, error } = await supabase.rpc("admin_no_show_decide", {
    report_id: id,
    decision,
    note: field(data, "note"),
  });
  if (error) return { error: safetyError(rpcCode(error))! };
  const path = `/admin/safety/${id}`;
  revalidatePath(path);
  if (decision === "lift") redirect(`${path}?done=noshow_lifted`);
  // What the database says went back, so that nobody is told of money that isn't coming.
  const { refunded_paise } = decided as unknown as { refunded_paise: number };
  redirect(`${path}?done=noshow_upheld&refunded=${Number(refunded_paise)}`);
}

/** Takes a closed report up again: a decision pressed by mistake. */
export async function reopenReport(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const id = uuidField(data, "report_id");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_report_reopen", {
    report_id: id,
    note: field(data, "note"),
  });
  if (error) return { error: safetyError(rpcCode(error))! };
  const path = `/admin/safety/${id}`;
  revalidatePath(path);
  redirect(`${path}?done=reopened`);
}
