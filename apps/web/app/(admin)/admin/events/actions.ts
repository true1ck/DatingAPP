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
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

async function decide(
  data: FormData,
  decision: "approve" | "request_changes",
): Promise<FormState> {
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
  redirect(`/admin/events?done=${decision === "approve" ? "approved" : "returned"}`);
}

export async function approveEvent(_: FormState, data: FormData): Promise<FormState> {
  return decide(data, "approve");
}

export async function returnEvent(_: FormState, data: FormData): Promise<FormState> {
  return decide(data, "request_changes");
}
