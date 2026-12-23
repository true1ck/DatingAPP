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

/** Stops the repeat alerts for an incident someone has picked up. */
export async function acknowledgeIncident(data: FormData) {
  await requireStaff(safetyRoles);
  const checkin = uuidField(data, "checkin_id");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_ack_alert", {
    alert_id: uuidField(data, "alert_id"),
  });
  const path = `/admin/safety/checkin/${checkin}`;
  if (error) redirect(`${path}?error=${encodeURIComponent(rpcCode(error))}`);
  revalidatePath(path);
  redirect(`${path}?done=acknowledged`);
}
