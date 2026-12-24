/** Shapes returned by the member RPCs (supabase/migrations/0022_safety.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";
import type { IncidentRecord, Person, Priority } from "./safety.ts";
import type { SupportItem } from "./support.ts";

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
    /** Set when the profile was refused for good. */
    rejected_final_at: string | null;
    review_note: string | null;
    /** Set once an erasure is on its way. */
    erase_after: string | null;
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
  /** Calls for help and missed check-ins on their dates, theirs or the other's. */
  incidents: IncidentRecord[];
  /** What the other person on a date said about them not turning up. */
  no_shows: NoShow[];
  support: SupportItem[];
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

export type NoShow = {
  date_id: string;
  outcome: "disputed" | "penalty" | "upheld" | "lifted";
  at: string;
  by: Person;
};

const noShowOutcomes: Record<NoShow["outcome"], string> = {
  disputed: "disputed, waiting for safety to decide",
  penalty: "counted against them",
  upheld: "upheld by staff",
  lifted: "taken back",
};

export function noShowWords(outcome: NoShow["outcome"]): string {
  return noShowOutcomes[outcome];
}

/** A penalty that can still be taken back. */
export function canLift(noShow: Pick<NoShow, "outcome">): boolean {
  return noShow.outcome === "penalty" || noShow.outcome === "upheld";
}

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

/**
 * The stage of joining, unless something overrides it: "Active" under a
 * Suspended tag reads as two answers.
 */
export function shownState(member: { state: string; suspended?: boolean; refused?: boolean }): string | null {
  return member.suspended || member.refused ? null : stateWords(member.state);
}

export function isBanned(account: Pick<MemberDetail["account"], "state">) {
  return account.state === "banned";
}

/** The app opens its list of messages only once someone has finished joining. */
export function appShowsMessages(state: string): boolean {
  return state === "approved" || state === "active" || state === "paused";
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
  penalty_lifted: "No-show penalty taken back",
  export_requested: "Copy of their data asked for",
  member_deletion_ordered: "Account deletion ordered",
  member_erasure_ordered: "Erasure ordered",
  profile_sent_to_safety: "Profile sent to the safety team",
  identity_viewed: "Identity details opened",
  identity_corrected: "Identity record corrected",
};

export function auditWords(action: string, meta?: AuditEntry["meta"]): string {
  // One action covers two things: without a date, only the pause was lifted and
  // the no-show still stands.
  if (action === "penalty_lifted" && meta && !meta.date_id) return "Booking pause lifted";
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
  dob_required: "Enter the date of birth on the ID.",
  name_required: "Enter the name as the ID has it.",
  name_digits: "A name has no numbers in it.",
  invalid_gender: "Choose what the ID says.",
  underage_dob: "That date makes them under 21. Send the profile to safety as under age instead.",
  no_change: "That is what the record already says.",
  id_number: "Leave ID numbers out of the reason.",
  invalid_phone: "Enter an Indian mobile number.",
  not_blocked: "That number has no under-age block.",
  still_removing: "That account is still being removed. Try again in a few minutes.",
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
  export_asked: "A copy is being made. It appears under data requests.",
  deletion: "Deletion ordered. They are signed out now and erased after the waiting period.",
  lifted: "Lifted. They are told.",
  messaged: "Message sent.",
  identity_corrected: "Identity record corrected.",
  unblocked: "The block is lifted. They can sign up with that number again.",
  date_cancelled: "Date cancelled. Both people are told and refunded.",
  refunded: "Refund queued. It goes to the payment provider within a minute.",
};

export function memberNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}

/** What an identity check recorded (`admin_identity`). */
export type IdentityRecord = {
  dob: string | null;
  legal_name: string | null;
  doc_kind: string | null;
  doc_gender: "woman" | "man" | null;
  doc_last4: string | null;
  checked_at: string | null;
};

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

/** `admin_members_by_state`: how many are at each step, and who is at one. */
export type MembersByState = {
  counts: Record<string, number>;
  members: {
    id: string;
    first_name: string | null;
    phone_e164: string | null;
    city_code: string | null;
    created_at: string;
    last_active_at: string | null;
    is_test: boolean;
  }[];
};
