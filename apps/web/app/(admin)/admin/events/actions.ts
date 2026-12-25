"use server";

// Approving an event, or sending it back (docs/api.md, section 11). The database
// checks the role and the vetting again, and writes the audit log.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { eventError } from "@/lib/admin/events";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { eventRoles, reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

async function decide(
  data: FormData,
  decision: "approve" | "request_changes",
): Promise<FormState> {
  const change = data.get("change") === "yes";
  await requireStaff(reviewerRoles);
  const id = String(data.get("event_id") ?? "");
  if (!isUuid(id)) return { error: eventError("not_pending")! };
  const note = String(data.get("note") ?? "").trim();
  if (decision === "request_changes" && (note.length < 5 || note.length > 500)) {
    return { error: eventError("note_required")!, fields: ["note"] };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_event_decide", {
    event_id: id,
    decision,
    ...(decision === "request_changes" ? { note } : {}),
  });
  if (error) return { error: eventError(rpcCode(error))! };
  revalidatePath("/admin/events");
  const done = change
    ? decision === "approve" ? "change_approved" : "change_refused"
    : decision === "approve" ? "approved" : "returned";
  redirect(`/admin/events?done=${done}`);
}

export async function approveEvent(_: FormState, data: FormData): Promise<FormState> {
  return decide(data, "approve");
}

export async function returnEvent(_: FormState, data: FormData): Promise<FormState> {
  return decide(data, "request_changes");
}

/** The café wasn't taking events that day, and this one goes ahead after all. */
export async function openEventNames(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(eventRoles);
  const id = String(data.get("event_id") ?? "");
  if (!isUuid(id)) return { error: eventError("not_found")! };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_event_venue_open", { event_id: id });
  if (error) return { error: eventError(rpcCode(error))! };
  revalidatePath("/admin/events");
  redirect(`/admin/events?done=${data.get("waiting") === "yes" ? "cafe_agreed" : "names_open"}`);
}

/** A correction to the words. The time, place and price stay the host's to change. */
export async function editEvent(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const id = String(data.get("event_id") ?? "");
  if (!isUuid(id)) return { error: eventError("not_found")! };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_event_edit", {
    event_id: id,
    title: String(data.get("title") ?? ""),
    description: String(data.get("description") ?? ""),
  });
  if (error) return { error: eventError(rpcCode(error))! };
  revalidatePath("/admin/events");
  redirect(`/admin/events/${id}?done=edited`);
}

/** Also used from a safety report about the event. */
export async function cancelEvent(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(eventRoles);
  const id = String(data.get("event_id") ?? "");
  if (!isUuid(id)) return { error: eventError("not_editable")! };
  const reason = String(data.get("reason") ?? "").trim();
  if (reason.length < 3 || reason.length > 300) {
    return { error: eventError("reason_required")!, fields: ["reason"] };
  }
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_event_cancel", { event_id: id, reason });
  if (error) return { error: eventError(rpcCode(error))! };
  revalidatePath("/admin/events");
  const report = String(data.get("report_id") ?? "");
  if (isUuid(report)) {
    revalidatePath(`/admin/safety/${report}`);
    redirect(`/admin/safety/${report}?done=event_cancelled`);
  }
  redirect("/admin/events?done=cancelled");
}
