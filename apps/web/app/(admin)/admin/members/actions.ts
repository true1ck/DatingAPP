"use server";

// What staff can do to a member. Each checks the role here; the database checks
// it again and writes the audit log. Also used from a safety report.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { memberError, paiseFrom, type MemberHit } from "@/lib/admin/members";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { memberLookupRoles, moneyRoles, safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export type SearchState = { error?: string; results?: MemberHit[] };

// packages/db-types was generated before 0024 added this function.
type Refund = (
  name: "admin_refund",
  args: { payment_id: string; amount_paise: number; note: string },
) => PromiseLike<{ error: { code?: string; message: string } | null }>;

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

/** The page the form was on: a report, or the member's own. */
function origin(data: FormData): string {
  const report = field(data, "report_id");
  if (isUuid(report)) return `/admin/safety/${report}`;
  const member = field(data, "user_id");
  return isUuid(member) ? `/admin/members/${member}` : "/admin/members";
}

function done(data: FormData, notice: string): never {
  const path = origin(data);
  revalidatePath(path);
  redirect(`${path}?done=${notice}`);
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
  const { error } = await (supabase.rpc.bind(supabase) as unknown as Refund)("admin_refund", {
    payment_id: field(data, "payment_id"),
    amount_paise: amount,
    note: field(data, "note"),
  });
  if (error) return failed(error);
  done(data, "refunded");
}
