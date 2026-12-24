/** Shapes returned by the member RPCs (supabase/migrations/0022_safety.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";
import type { Person, Priority } from "./safety.ts";

export type MemberHit = {
  id: string;
  first_name: string | null;
  age: number | null;
  city_code: string | null;
  state: string;
  suspended: boolean;
  is_test: boolean;
};

export type AuditEntry = {
  at: string;
  action: string;
  actor_kind: string;
  actor_id: string | null;
  meta: Record<string, unknown> | null;
};

export type MemberDetail = {
  profile: {
    id: string;
    first_name: string | null;
    age: number | null;
    gender: string | null;
    city_code: string | null;
    area: string | null;
    intent: string | null;
    job_title: string | null;
    company: string | null;
    education: string | null;
    photos: { path: string; moderation: string }[];
    prompts: { question: string; answer: string }[];
  };
  account: {
    phone_e164: string | null;
    email: string | null;
    created_at: string;
    last_active_at: string | null;
    state: string;
    suspended_at: string | null;
    suspend_reason: string | null;
    reliability: number | null;
    cooldown_until: string | null;
    is_test: boolean;
  };
  verification: {
    status: string;
    provider: string;
    completed_at: string | null;
    doc_last4: string | null;
  } | null;
  intros: { intro_id: string; status: string; sent_at: string | null; with: Person }[];
  dates: {
    date_id: string;
    status: string;
    starts_at: string | null;
    venue_name: string | null;
    cancel_kind: string | null;
    with: Person;
  }[];
  payments: {
    payment_id: string;
    date_id: string | null;
    purpose: string;
    amount_paise: number;
    status: string;
    created_at: string;
  }[];
  reports_by: MemberReport[];
  reports_about: MemberReport[];
  audit: AuditEntry[];
};

export type MemberReport = {
  id: string;
  category: string;
  priority: Priority;
  status: string;
  created_at: string;
  resolution?: string | null;
};

const states: Record<string, string> = {
  new: "Just signed up",
  phone_verified: "Phone verified",
  id_verified: "Identity verified",
  interview_done: "Interview done",
  profile_submitted: "Profile waiting for review",
  approved: "Approved",
  rejected: "Profile needs changes",
  active: "Active",
  paused: "Paused by them",
  banned: "Banned",
  deleted: "Account deleted",
};

export function stateWords(state: string): string {
  return Object.hasOwn(states, state) ? states[state]! : words(state);
}

export function isBanned(account: Pick<MemberDetail["account"], "state">) {
  return account.state === "banned";
}

/** The app opens its list of messages only once someone has finished joining. */
export function appShowsMessages(state: string): boolean {
  return state === "approved" || state === "active" || state === "paused";
}

/** Money can be returned on these. */
export function refundable(status: string): boolean {
  return status === "captured" || status === "partially_refunded";
}

/** Rupees typed by a person, in paise. Null for anything that isn't an amount. */
export function paiseFrom(text: string): number | null {
  const match = /^\s*₹?\s*(\d{1,6})(?:\.(\d{1,2}))?\s*$/.exec(text);
  if (!match) return null;
  const paise = Number(match[1]) * 100 + Number((match[2] ?? "").padEnd(2, "0"));
  return paise > 0 ? paise : null;
}

const actions: Record<string, string> = {
  member_suspended: "Suspended",
  member_unsuspended: "Suspension lifted",
  member_banned: "Banned",
  member_unbanned: "Ban lifted",
  member_messaged: "Sent a message",
  profile_approve: "Profile approved",
  profile_reject: "Profile refused for good",
  profile_reopened: "Refusal taken back",
  profile_request_changes: "Profile sent back for changes",
  no_show_penalty: "Booking paused for not turning up",
  member_viewed: "Viewed",
};

export function auditWords(action: string): string {
  return Object.hasOwn(actions, action) ? actions[action]! : words(action);
}

/** The reason, note or message recorded with a decision, if any. */
export function auditNote(meta: AuditEntry["meta"]): string | null {
  for (const key of ["reason", "note", "text"]) {
    const value = meta?.[key];
    if (typeof value === "string" && value) return value;
  }
  return null;
}

const messages: ErrorTable = {
  too_short: "Type at least 2 characters.",
  too_long: "Keep it under 500 characters.",
  reason_required: "Say why, in 5 to 500 characters.",
  not_allowed: "Your role can't do this, or you're trying it on your own account.",
  note_required: "Say why, in 5 to 500 characters.",
  too_much: "That is more than is left to refund.",
  not_captured: "There is no money to return on this payment.",
  bad_amount: "Enter an amount in rupees, such as 399 or 199.50.",
  not_open: "That date has started or is already cancelled.",
  nothing_to_lift: "There is nothing left to lift. Reload the page.",
  not_found: "That isn't there any more. Reload the page.",
  request_pending: "A copy is already being made. It will appear under data requests.",
  already_ordered: "Their data is already due to be erased.",
};

export function memberError(code: unknown): string | null {
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  suspended: "Suspended.",
  unsuspended: "Suspension lifted.",
  banned: "Banned. Their dates are cancelled and sign-in stops within a minute.",
  unbanned: "Ban lifted. Sign-in works again within a minute.",
  reopened: "Reopened. They are told they can send their profile in again.",
  lifted: "Lifted. They are told.",
  messaged: "Message sent.",
  date_cancelled: "Date cancelled. Both people are told and refunded.",
  refunded: "Refund queued. It goes to the payment provider within a minute.",
};

export function memberNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}

/** A banned or suspended member, with what they wrote since (`admin_restricted_members`). */
export type RestrictedMember = {
  user_id: string;
  first_name: string | null;
  phone_e164: string | null;
  /** "rejected": the profile was refused for good. */
  status: "banned" | "suspended" | "rejected";
  since: string;
  reason: string | null;
  by: { id: string; email: string | null } | null;
  history: { action: string; at: string; by: string | null; reason: string | null }[];
  appeals: {
    request_id: string;
    reference: string;
    topic: string;
    message: string;
    status: string;
    created_at: string;
    replies: { from: "mila" | "member"; text: string; at: string }[];
  }[];
};
