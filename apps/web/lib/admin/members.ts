/** Shapes returned by the member RPCs (supabase/migrations/0022_safety.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { formatDate, formatDateTime, words } from "../format.ts";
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
  /** The staff member's address, on entries someone may have to answer for. */
  by?: string;
  /** On a cancelled date: which one. `with` is gone with an erased account. */
  date?: { starts_at?: string | null; venue_name?: string | null; with?: Person };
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
    /** How long a deleted account waits before it is erased. */
    deletion_days: number;
    /** Erasure has begun: signing in doesn't bring it back. */
    erasing?: boolean;
    /** A safety case or a date under way holds the erasure. */
    erasure_held?: boolean;
    closed_underage?: boolean;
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
    cancelled_at: string | null;
    /** The member who cancelled it, where one did. */
    cancelled_by: Person | null;
    /** Where a closed account is why: this member's, or the other one's. */
    closed_account?: "theirs" | "other" | null;
    /** What staff wrote when they cancelled it. */
    cancel_note: string | null;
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
  /** Left out for staff who don't work safety. */
  created_at?: string;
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
  lifted: "lifted by staff",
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

export function stateWords(state: string, closedUnderage = false): string {
  if (closedUnderage) return "Closed as under age";
  return Object.hasOwn(states, state) ? states[state]! : words(state);
}

/**
 * The stage of joining, unless something overrides it: "Active" under a
 * Suspended tag reads as two answers.
 */
export function shownState(member: {
  state: string;
  suspended?: boolean;
  refused?: boolean;
  closedUnderage?: boolean;
}): string | null {
  return member.suspended || member.refused ? null : stateWords(member.state, member.closedUnderage);
}

/** Whether a due erasure is waiting on a safety case or a date under way. */
export function erasureWaits(
  account: Pick<MemberDetail["account"], "erase_after" | "erasure_held">,
  now: Date = new Date(),
): boolean {
  return Boolean(account.erasure_held) && account.erase_after !== null && new Date(account.erase_after) <= now;
}

/** What became of a closed account, said before anyone tells its owner otherwise. */
export function goneWords(
  account: Pick<
    MemberDetail["account"],
    "erase_after" | "erasing" | "erasure_held" | "closed_underage"
  >,
  now: Date = new Date(),
): string {
  const waits = erasureWaits(account, now);
  const held = "no safety case about them or one of their dates is open and no date of theirs is under way";
  if (account.closed_underage) {
    return `This account was closed as under age. They can't sign in or take it back, and their number is refused for 90 days. ${
      waits ? `It is erased once ${held}.` : "It is being erased."
    } Who closed it is under History.`;
  }
  const start = "This account was deleted. Who deleted it, and why, is under History.";
  if (account.erasing) {
    return `${start} It is being erased and can't be taken back.${waits ? ` Erasing waits until ${held}.` : ""}`;
  }
  if (waits) {
    return `${start} Until it is erased they can take it back by signing in. Erasing waits until ${held}.`;
  }
  return account.erase_after
    ? `${start} Until it is erased on ${formatDate(account.erase_after)}, they can take it back by signing in.`
    : start;
}

export function isBanned(account: Pick<MemberDetail["account"], "state">) {
  return account.state === "banned";
}

/** The app opens its list of messages only once someone has finished joining. */
export function appShowsMessages(state: string): boolean {
  return state === "approved" || state === "active" || state === "paused";
}

/**
 * Who ends up with a copy staff ask for. Only a banned or deleted account's can
 * be downloaded here (an owner's job): an open one is its member's alone.
 */
export function exportEffect(state: string): string {
  const start = "For a request that reaches you outside the app.";
  return state === "banned" || state === "deleted"
    ? `${start} They can't sign in for it: an owner downloads it under Data requests and sends it to them.`
    : `${start} They are told, and download it in the app. No one on the staff can download the copy of an open account: if they can't sign in because their number has changed, have it moved to the new one first (the staff guide says how).`;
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
  identity_corrected: "Identity record corrected",
  account_deleted: "Account deleted in the app",
  account_restored: "Deletion taken back",
  account_erased_for_inactivity: "Closed for not being used",
  date_cancelled: "Date cancelled",
  export_made: "Copy of their data made",
  export_failed: "Copy of their data could not be made",
  export_downloaded: "Copy of their data downloaded",
  closed_as_underage: "Closed as under age",
  underage_refused: "Number refused as under age",
  member_verified: "Identity check passed on a call",
  verification_refused: "Identity check failed on a call",
  gender_corrected: "Corrected their gender",
  verification_call_missed: "Didn't answer the identity call",
  identity_viewed: "Identity details opened",
  selfie_asked: "Asked for a new selfie",
  selfie_accepted: "New selfie accepted",
  selfie_refused: "New selfie refused",
  selfie_viewed: "Selfie opened",
  selfie_check_read: "New selfie check opened",
};

export function auditWords(action: string, meta?: AuditEntry["meta"]): string {
  // One action covers two things: without a date, only the pause was lifted and
  // the no-show still stands.
  if (action === "penalty_lifted" && meta && !meta.date_id) return "Booking pause lifted";
  // A café or staff took the time off sale while the date was on it.
  if (action === "date_time_closed") {
    return meta?.by_kind === "partner" ? "The café closed their time" : "Their time was taken off sale";
  }
  // Kept for the one who stays when the other account is erased.
  if (action === "date_with_closed_account") {
    if (meta?.cancel_kind === "account") return "Date cancelled: the other person's account was closed";
    return meta?.status === "cancelled"
      ? "Date cancelled, with an account since erased"
      : "A date with an account since erased";
  }
  return Object.hasOwn(actions, action) ? actions[action]! : words(action);
}

/**
 * Who did an entry of the history, or "" where the words say enough. `emails` is
 * what the viewer may know of other staff.
 */
export function actorWords(
  entry: Pick<AuditEntry, "actor_id" | "actor_kind" | "by"> & { action?: string },
  viewerId: string,
  emails: ReadonlyMap<string, string>,
): string {
  // The server writes these after what a person did: "automatically" would tell
  // whoever takes the call that nobody did it.
  if (entry.action === "date_with_closed_account" || entry.action === "underage_refused") return "";
  if (entry.actor_kind === "partner") return "";
  if (entry.actor_id === viewerId) return "by you";
  if (entry.actor_kind === "staff") {
    return `by ${entry.by ?? emails.get(entry.actor_id ?? "") ?? "staff"}`;
  }
  if (entry.actor_kind === "member") return "by them";
  return entry.actor_kind === "system" ? "automatically" : `by ${entry.actor_kind}`;
}

/** Which date an entry is about, or null. */
export function entryDate(entry: Pick<AuditEntry, "date">): string | null {
  const date = entry.date;
  if (!date) return null;
  const when = date.starts_at ? formatDateTime(date.starts_at) : "a date with no time yet";
  const where = date.venue_name ? ` at ${date.venue_name}` : "";
  return date.with ? `${when}${where} with ${date.with.first_name || "Unnamed"}` : `${when}${where}`;
}

/** A date still to come, which can be cancelled. */
export function isToCome(
  date: Pick<MemberDetail["dates"][number], "status" | "starts_at">,
  now: Date = new Date(),
): boolean {
  return (
    ["pending_slot", "pending_payment", "booked"].includes(date.status) &&
    (date.starts_at === null || new Date(date.starts_at) > now)
  );
}

/** What closing an account does to its dates, said before it is done; empty when it has none. */
export function datesLostWords(dates: MemberDetail["dates"], now: Date = new Date()): string {
  const coming = dates.filter((date) => isToCome(date, now));
  if (coming.length === 0) return "";
  const listed = coming
    .map((d) => `${d.starts_at ? formatDateTime(d.starts_at) : "no time yet"} with ${d.with.first_name || "Unnamed"}`)
    .join("; ");
  const what =
    coming.length === 1
      ? `Their date (${listed}) is cancelled at once and the other person refunded`
      : `Their ${coming.length} dates (${listed}) are cancelled at once and the other people refunded`;
  return `${what}. Taking the account back does not bring a date back.`;
}

/** Who cancelled a date and what was written, where either is known. */
export function cancelledWords(
  date: Pick<MemberDetail["dates"][number], "cancelled_by" | "cancel_note" | "closed_account">,
): string | null {
  if (date.cancel_note) return `Staff cancelled it: ${date.cancel_note}`;
  if (date.closed_account === "other") return "The other person's account was closed.";
  if (date.closed_account === "theirs") return "Their account was closed.";
  return date.cancelled_by ? `Cancelled by ${date.cancelled_by.first_name || "Unnamed"}.` : null;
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
  underage_dob:
    "That date makes them under 21. To close the account for that, use “Close the account as under age” under What you can do.",
  confirm_underage: "Tick the box to say they are under age.",
  not_underage: "That date of birth makes them old enough. Check it before closing anything.",
  not_verified: "They haven't passed an identity check. Record their age on that call instead.",
  banned: "This account is banned, which already keeps them out.",
  already_closed: "Someone has already closed that report. Reload the page.",
  no_change: "That is what the record already says.",
  id_number: "Leave ID numbers out of the reason.",
  invalid_phone: "Enter an Indian mobile number.",
  not_blocked: "That number has no under-age block.",
  still_removing: "That account isn't erased yet: it takes a few minutes, or waits for an open safety case about it, or a date of theirs that is under way.",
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
  selfie_asked: "Asked. They are told, and get no new introductions until you accept it.",
  identity_corrected: "Identity record corrected.",
  underage_closed:
    "Closed as under age. They are texted, their number is refused for 90 days and the account is being erased (after any open safety case about it is closed, or any date of theirs that is under way). If it was a mistake, an owner can lift the block under Safety, then Bans and appeals.",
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
