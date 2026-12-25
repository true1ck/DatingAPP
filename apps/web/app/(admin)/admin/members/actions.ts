"use server";

// What staff can do to a member. Each checks the role here; the database checks
// it again and writes the audit log. Also used from a safety report, and the
// refund from the payments page.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { functionCode } from "@/lib/admin/invite";
import { memberError, paiseFrom, type MemberHit } from "@/lib/admin/members";
import { paymentsPath, paymentView } from "@/lib/admin/payments";
import { selfieError } from "@/lib/admin/trust";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { memberLookupRoles, moneyRoles, ownerOnly, privacyRoles, safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export type SearchState = { error?: string; results?: MemberHit[] };

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

/** A search is posted, so that a phone number never lands in an address. */
export async function searchMembers(_: SearchState, data: FormData): Promise<SearchState> {
  await requireStaff(memberLookupRoles);
  const q = field(data, "q");
  if (q.length < 2) return { error: memberError("too_short")! };
  const supabase = await createClient();
  const { data: found, error } = await supabase.rpc("admin_member_search", { q });
  if (error) return { error: memberError(rpcCode(error))! };
  return { results: found as unknown as MemberHit[] };
}

/** The page the form was on: payments, the bans list, a report, or the member's own. */
function origin(data: FormData): string {
  if (field(data, "back") === "payments") return paymentsPath(paymentView(field(data, "show")));
  if (field(data, "back") === "bans") return "/admin/safety/bans";
  const report = field(data, "report_id");
  if (isUuid(report)) return `/admin/safety/${report}`;
  const member = field(data, "user_id");
  return isUuid(member) ? `/admin/members/${member}` : "/admin/members";
}

function done(data: FormData, notice: string): never {
  const path = origin(data);
  revalidatePath(path.split("?")[0]!);
  redirect(`${path}${path.includes("?") ? "&" : "?"}done=${notice}`);
}

const failed = (error: { code?: string; message: string }): FormState => ({
  error: memberError(rpcCode(error))!,
});

export async function suspendMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_suspend", {
    user_id: field(data, "user_id"),
    reason: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "suspended");
}

export async function askNewSelfie(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_ask_new_selfie", {
    user_id: field(data, "user_id"),
    note: field(data, "note"),
  });
  if (error) {
    const code = rpcCode(error);
    return { error: (code === "not_verified" ? selfieError(code) : memberError(code))! };
  }
  done(data, "selfie_asked");
}

export async function unsuspendMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_unsuspend", {
    user_id: field(data, "user_id"),
    note: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "unsuspended");
}

export async function banMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_ban", {
    user_id: field(data, "user_id"),
    reason: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "banned");
}

export async function unbanMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_unban", {
    user_id: field(data, "user_id"),
    note: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "unbanned");
}

/** Takes back a final refusal, so that they can send their profile in again. */
export async function reopenProfile(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_reopen_profile", {
    user_id: field(data, "user_id"),
    note: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "reopened");
}

/** Ends the pause after a no-show; with a date, takes the no-show itself back. */
export async function liftPenalty(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const date = field(data, "date_id");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_lift_penalty", {
    user_id: field(data, "user_id"),
    note: field(data, "note"),
    date_id: isUuid(date) ? date : undefined,
  });
  if (error) return failed(error);
  done(data, "lifted");
}

/** A copy of everything held about them, for someone who can't ask in the app. */
export async function requestExport(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(privacyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_request_export", {
    user_id: field(data, "user_id"),
    reason: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "export_asked");
}

/** Deletes the account as if they had asked in the app, after the same wait. */
export async function deleteMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(privacyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_delete_member", {
    user_id: field(data, "user_id"),
    reason: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "deletion");
}

export async function messageMember(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(memberLookupRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_message_member", {
    user_id: field(data, "user_id"),
    text: field(data, "text"),
  });
  if (error) return failed(error);
  done(data, "messaged");
}

export async function cancelDate(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_cancel_date", {
    date_id: field(data, "date_id"),
    note: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "date_cancelled");
}

export async function refundPayment(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(moneyRoles);
  const amount = paiseFrom(field(data, "amount"));
  if (amount === null) return { error: memberError("bad_amount")!, fields: ["amount"] };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_refund", {
    payment_id: field(data, "payment_id"),
    amount_paise: amount,
    note: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "refunded");
}

/** A typo on the identity call: date of birth, name or gender as the ID has them. */
export async function correctIdentity(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_identity_correct", {
    user_id: field(data, "user_id"),
    dob: field(data, "dob"),
    legal_name: field(data, "legal_name"),
    doc_gender: field(data, "doc_gender"),
    reason: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "identity_corrected");
}

/** A verified account that is under age: closed and erased as the identity call would. */
export async function closeUnderage(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(safetyRoles);
  if (data.get("confirm") !== "yes") {
    return { error: memberError("confirm_underage")!, fields: ["confirm"] };
  }
  const report = field(data, "report_id");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_close_underage", {
    user_id: field(data, "user_id"),
    reason: field(data, "note"),
    dob: field(data, "dob") || undefined,
    report_id: isUuid(report) ? report : undefined,
  });
  if (error) return failed(error);
  // The account is erased within the minute: back to a page that will still be there.
  const path = isUuid(report) ? `/admin/safety/${report}` : "/admin/members";
  revalidatePath(path);
  redirect(`${path}?done=underage_closed`);
}

/** Someone refused as under age by mistake: their number may sign up again. */
export async function unblockUnderage(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const { error } = await supabase.functions.invoke("admin-unblock-phone", {
    body: { phone: field(data, "phone"), reason: field(data, "note") },
  });
  if (error) return { error: memberError(await functionCode(error)) ?? "That didn't work. Try again." };
  done(data, "unblocked");
}
