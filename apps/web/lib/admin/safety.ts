/** Shapes returned by the safety RPCs (supabase/migrations/0022_safety.sql, 0036). */
import { errorText, type ErrorTable } from "../errors.ts";
import { formatDateTime, rupees, waitingFor, words } from "../format.ts";

export type Priority = "p0" | "p1" | "p2";

export type Person = { id: string; first_name: string | null };

export type SafetyDate = {
  date_id: string;
  venue_name: string;
  venue_address: string;
  starts_at: string;
  status: string;
  cancelled_at: string | null;
  cancel_kind: string | null;
  share_link_active: boolean;
  other: Person | null;
};

export type SafetyItem = {
  /** A report someone made, or a check-in that needs a person. */
  item: "report" | "checkin";
  id: string;
  priority: Priority;
  /** A report category, or missed, need_help, missed_offline. */
  category: string;
  opened_at: string;
  respond_by: string;
  overdue: boolean;
  status: string;
  assigned_to: string | null;
  reporter: (Person & { phone_e164: string | null }) | null;
  reported: (Person & { open_reports: number }) | null;
  date: SafetyDate | null;
  details: string | null;
  /** Set when a member of staff sent it to safety, as a reviewer does. */
  raised_by_staff?: { by: string | null; at: string } | null;
  /** A member made it, and their account has since been erased. */
  by_member?: boolean;
};

/** Who raised a report, for its line in the queue. */
export function raisedWords(
  item: Pick<SafetyItem, "reporter" | "raised_by_staff" | "by_member">,
): string {
  if (item.reporter) return `From ${item.reporter.first_name || "Unnamed"}`;
  if (item.by_member) return "From a member (account since erased)";
  if (!item.raised_by_staff) return "Raised automatically";
  return `From a reviewer (${item.raised_by_staff.by ?? "no longer staff"})`;
}

export type EvidenceMessage = {
  id: string;
  sender_id: string;
  body: string;
  created_at: string;
  held: boolean;
  deleted_at: string | null;
};

export type EvidenceProfile = {
  first_name?: string | null;
  age?: number | null;
  gender?: string | null;
  city_code?: string | null;
  job_title?: string | null;
  company?: string | null;
  education?: string | null;
  prompts?: { question: string; answer: string }[];
  /** Storage paths, as they were when the report was made. */
  photos?: string[];
};

export type ClaimantPayment = {
  payment_id: string;
  amount_paise: number;
  status: string;
  refundable_paise: number;
};

/** A date pass one of the two paid for the date in question. */
export type DatePayment = ClaimantPayment & { user_id: string };

/** A disputed or penalised no-show claim on the report's date. */
export type NoShowClaim = {
  date_id: string;
  claimant_id: string;
  outcome: "disputed" | "penalty" | "upheld" | "lifted";
};

/**
 * The words for deciding a no-show claim, from the claimant's side: the one whose
 * feedback says the other didn't turn up. Either party may have raised the report
 * (the penalised one disputes too), so who raised it says nothing.
 */
export function noShowDecision(
  report: { reporter: Person | null; reported: Person | null; no_show?: NoShowClaim | null },
  /** What of the claimant's date pass can still go back, where it has been read. */
  claimantRefundable?: number,
) {
  const people = [report.reporter, report.reported];
  const claimantAt = people.findIndex((p) => p?.id === report.no_show?.claimant_id);
  const claimant = people[claimantAt]?.first_name || "Unnamed";
  const other = people[claimantAt === 0 ? 1 : 0]?.first_name || "the other person";
  const applied = report.no_show?.outcome === "penalty";
  const back =
    claimantRefundable === undefined
      ? `${claimant}'s date pass, if one was paid, is refunded.`
      : claimantRefundable > 0
        ? `${claimant}'s date pass (${rupees(claimantRefundable)}) is refunded.`
        : `${claimant} has no date pass money left to refund, so nothing is paid back.`;
  return {
    claim: `${claimant} says ${other} didn't turn up.`,
    applied: `Nothing said ${other} came, so the penalty was applied to ${other} on its own.`,
    upholdSummary: `Uphold: ${other} didn't come`,
    upholdEffect: applied
      ? `${claimant}'s claim stands: ${other} keeps the penalty already applied, and nothing else changes. An owner or safety staff can take it back from ${other}'s member page.`
      : `${claimant}'s claim stands: ${other} gets no new introductions or bookings for 14 days and is marked as less reliable. ${back} An owner or safety staff can take the penalty back from ${other}'s member page.`,
    liftEffect: applied
      ? `Nobody is penalised: the penalty already applied to ${other} is taken back. A refund already made stays.`
      : `Nobody is penalised: ${claimant}'s claim is turned down. A refund already made stays.`,
  };
}

/** The event a report was raised from. */
export type ReportedEvent = {
  event_id: string;
  title: string;
  starts_at: string;
  ends_at: string;
  city_code: string;
  venue_name: string;
  host: { id: string; name: string };
  status: "not_approved" | "live" | "past" | "cancelled";
  going: number;
};

export function eventStateWords(status: ReportedEvent["status"]): string {
  const known = {
    not_approved: "Not approved",
    live: "Live: members can see it",
    past: "Over",
    cancelled: "Cancelled",
  };
  return known[status];
}

export type ReportDetail = SafetyItem & {
  /** For a report nobody made about a chat or a note: the one it was written to. */
  other_person?: (Person & { phone_e164: string | null }) | null;
  resolution: string | null;
  no_show?: NoShowClaim | null;
  event?: ReportedEvent | null;
  date_payments: DatePayment[];
  closed: { at: string; by: string | null } | null;
  notes: { text: string; at: string; by: string | null }[];
  /** Set while the report waits for someone else: a reply, a call back, the police. */
  waiting_since: string | null;
  evidence: { messages: EvidenceMessage[]; profile: EvidenceProfile };
  history: {
    id: string;
    category: string;
    priority: Priority;
    status: string;
    created_at: string;
    resolution: string | null;
  }[];
  other_dates: {
    date_id: string;
    /** Null while a time is being chosen. */
    starts_at: string | null;
    venue_name: string | null;
    status: string;
    with: Person;
  }[];
  /** An open report or a suspension keeps them from booking. */
  reported_held?: boolean;
};

/** A row of public.date_checkins, as safety staff may read it. */
export type CheckinRow = {
  id: string;
  date_id: string;
  user_id: string;
  due_at: string;
  answered_at: string | null;
  answer: string | null;
};

/** What a row of feedback says about who turned up. */
export function saidWords(said: Pick<Feedback, "showed_up" | "was_there">): string {
  // An answer to "they didn't come" says only whether the member was there.
  if (said.was_there !== null) {
    return said.was_there ? "Answered that they were there" : "Answered that they couldn't make it";
  }
  return `Said the other person ${said.showed_up ? "turned up" : "did not turn up"}`;
}

/** A row of public.feedback: what a member said about a date. */
export type Feedback = {
  user_id: string;
  /** Whether the other person turned up; null for an answer to "you didn't come". */
  showed_up: boolean | null;
  was_there: boolean | null;
  meet_again: string | null;
  matched_profile: string | null;
  felt_safe: boolean | null;
  comment: string | null;
  created_at: string;
};

const categories: Record<string, string> = {
  fake: "Fake profile",
  harassment: "Harassment",
  scam: "Scam or asking for money",
  safety: "Safety",
  underage: "Under age",
  inappropriate: "Inappropriate behaviour",
  no_show: "Disputed no-show",
  other: "Something else",
  need_help: "Asked for help",
  missed: "Missed check-in",
  missed_offline: "Missed check-in (the server was off)",
};

export function categoryWords(category: string): string {
  return Object.hasOwn(categories, category) ? categories[category]! : words(category);
}

export function priorityWords(priority: Priority): string {
  return priority === "p0" ? "Urgent (P0)" : priority === "p1" ? "Priority P1" : "Priority P2";
}

export function statusWords(status: string): string {
  const known: Record<string, string> = {
    open: "Open",
    in_review: "Being looked at",
    actioned: "Closed: action taken",
    dismissed: "Closed: dismissed",
    resolved: "Closed",
  };
  return Object.hasOwn(known, status) ? known[status]! : words(status);
}

/** Open work, as opposed to something already closed. */
export function isOpen(item: Pick<SafetyItem, "status">): boolean {
  return item.status === "open" || item.status === "in_review";
}

export const queueViews = [
  { key: "all", label: "Everything" },
  { key: "incidents", label: "Incidents" },
  { key: "reports", label: "Reports" },
  { key: "no-shows", label: "No-show disputes" },
] as const;

export type QueueView = (typeof queueViews)[number]["key"];

export function queueView(value: unknown): QueueView {
  return queueViews.find((v) => v.key === value)?.key ?? "all";
}

/** The server's order (open first, most urgent first) is kept. */
export function inView<T extends Pick<SafetyItem, "item" | "category">>(
  items: T[],
  view: QueueView,
): T[] {
  switch (view) {
    case "incidents":
      return items.filter((i) => i.item === "checkin");
    case "reports":
      return items.filter((i) => i.item === "report" && i.category !== "no_show");
    case "no-shows":
      return items.filter((i) => i.item === "report" && i.category === "no_show");
    default:
      return items;
  }
}

/** "Answer due in 12 min" or "12 min late". */
export function dueWords(respondBy: string, now: Date = new Date()): string {
  const due = new Date(respondBy);
  return due.getTime() >= now.getTime()
    ? `answer due in ${waitingFor(now.toISOString(), due)}`
    : `${waitingFor(respondBy, now)} late`;
}

/** The reference a member was given for their report. */
export function reportReference(id: string): string {
  return `R-${id.replaceAll("-", "").slice(0, 8).toUpperCase()}`;
}

export function mapsUrl(name: string, address: string): string {
  return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(`${name}, ${address}`)}`;
}

export function telUrl(phone: string): string {
  return `tel:${phone.replace(/[^+0-9]/g, "")}`;
}

/** What each decision on a report does, said before it is made. */
export const reportActions = [
  {
    action: "dismiss",
    confirm: "Dismiss report",
    label: "Dismiss",
    heading: "Dismiss this report",
    effect:
      "Nothing changes for the member it is about. The person who raised it is told we reviewed it. " +
      "If you press this by mistake, you can reopen the report.",
  },
  {
    action: "warn",
    confirm: "Send warning",
    label: "Warn",
    heading: "Send a warning",
    effect:
      "The member gets our standard warning (not your note). The person who raised it is told we acted.",
  },
  {
    action: "suspend",
    confirm: "Suspend member",
    label: "Suspend",
    heading: "Suspend this member",
    effect:
      "They get no introductions, can't book and can't send messages until you lift it. " +
      "They are told in the app. Dates already booked stay: cancel them above if they shouldn't go ahead.",
  },
  {
    action: "ban",
    confirm: "Ban member",
    label: "Ban",
    heading: "Ban this member",
    effect:
      "Their upcoming dates are cancelled and the other people refunded, they are signed out, " +
      "and their number can't sign in again. A ban can be lifted, but nothing cancelled comes back.",
  },
] as const;

export type ReportActionName = (typeof reportActions)[number]["action"];

/** The same, where nobody is waiting to hear: a reviewer's report, or an automatic one. */
export function actionEffect(
  action: (typeof reportActions)[number],
  report: Pick<SafetyItem, "reporter" | "raised_by_staff">,
): string {
  if (report.reporter) return action.effect;
  if (action.action === "dismiss") {
    const seen = report.raised_by_staff ? " The reviewer sees that you dismissed it." : "";
    return `Nothing changes for the member it is about.${seen} If you press this by mistake, you can reopen the report.`;
  }
  return action.effect.replace(" The person who raised it is told we acted.", "");
}

/**
 * A closed report that can be decided again. A claim about who turned up moved
 * money, and a closure as under age erased the account.
 */
export function canReopen(report: Pick<ReportDetail, "status" | "resolution" | "reported">): boolean {
  return (
    !isOpen(report) &&
    report.reported !== null &&
    !/^(no_show |underage: )/.test(report.resolution ?? "")
  );
}

export const checkinOutcomes = [
  { value: "safe", label: "Safe: I reached them and they're fine" },
  { value: "unreachable", label: "Unreachable: I couldn't reach them and have stopped trying" },
  { value: "police", label: "Police: I called the police or emergency services" },
] as const;

const messages: ErrorTable = {
  already_closed: "Someone has already closed this.",
  nothing_to_record: "Write a note, change the priority or change whether it's waiting.",
  too_long: "Keep it under 1000 characters.",
  note_required: "Say what happened or why, in 5 to 500 characters.",
  reason_required: "Say why, in 5 to 300 characters.",
  invalid_action: "Choose what to do.",
  not_closed: "This report is open. Reload the page.",
  account_gone: "That account no longer exists.",
  final_decision: "This decision can't be opened again. Take a penalty back from the member's page.",
  already_ordered: "This account is already being erased.",
  not_underage: "That date of birth makes them old enough. Check it before closing anything.",
  not_verified: "They haven't passed an identity check. Record their age on that call instead.",
  banned: "This account is banned, which already keeps them out.",
  id_number: "Leave ID numbers out of the note.",
  dob_required: "Enter the date of birth on the ID.",
  confirm_underage: "Tick the box to say they are under age.",
  invalid_outcome: "Choose how it ended.",
  not_open: "That date has started or is already cancelled.",
  no_claim: "There is no no-show claim on this report.",
  answer_pending: "They have been asked for their side and still have time. Decide later.",
  invalid_decision: "Uphold the claim or lift it.",
  already_claimed: "Someone else is on this. Take it over only if they can't be reached.",
  not_allowed: "Your role can't do this, or it concerns you.",
};

export function safetyError(code: unknown): string | null {
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  claim: "It's yours. Others can see that someone is on it.",
  dismiss: "Dismissed.",
  noted: "Saved on the report.",
  warn: "Warning sent and the report closed.",
  suspend: "Member suspended and the report closed.",
  ban: "Member banned and the report closed.",
  checkin_closed: "Incident closed.",
  taken: "It's yours, and the repeat alerts have stopped. The incident stays open.",
  noshow_upheld: "Upheld. Both are told.",
  reopened: "Reopened. It's yours to decide again.",
  underage_closed:
    "Closed as under age. They are texted, their number is refused for 90 days and the account is being erased (after any open safety case about it is closed, or any date of theirs that is under way). If it was a mistake, an owner can lift the block under Safety, then Bans and appeals.",
  noshow_lifted: "Lifted. Nobody is penalised, and both are told.",
  event_cancelled: "Event cancelled. The guests and the host are told.",
  date_cancelled: "Date cancelled. Both people are told and refunded.",
  refunded: "Refund queued. It goes to the payment provider within a minute.",
};

/** Only known notices are turned into words. `refunded` is in paise, from the address. */
export function safetyNotice(code: unknown, refunded?: unknown): string | null {
  const said = typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
  if (code !== "noshow_upheld" || typeof refunded !== "string" || !/^\d{1,9}$/.test(refunded)) {
    return said;
  }
  return Number(refunded) > 0
    ? `${said} ${rupees(Number(refunded))} of the date pass is being refunded to the one who made the claim.`
    : `${said} No money is refunded by this: what each paid is shown below.`;
}

/** What became of the date a report is about, so nobody thinks a cancelled one is still on. */
export function dateStateWords(
  date: Pick<SafetyDate, "status" | "cancelled_at">,
  reportedAt: string,
): string {
  if (date.status === "cancelled") {
    if (!date.cancelled_at) return "Cancelled";
    // Reporting from the app cancels the date in the same moment.
    const after = new Date(date.cancelled_at).getTime() - new Date(reportedAt).getTime();
    if (after < -60_000) return "Already cancelled when this was reported";
    return after <= 60_000
      ? "Cancelled when this was reported"
      : `Cancelled on ${formatDateTime(date.cancelled_at)}`;
  }
  const known: Record<string, string> = {
    booked: "Booked",
    pending_slot: "No time chosen yet",
    pending_payment: "Not confirmed: waiting for payment",
    completed: "Marked as completed",
    no_show: "Marked as a no-show",
  };
  return Object.hasOwn(known, date.status) ? known[date.status]! : words(date.status);
}

const decisions: Record<string, string> = {
  underage: "Closed as under age",
  dismiss: "Dismissed",
  warn: "Warning sent",
  suspend: "Suspended",
  ban: "Banned",
  "no_show uphold": "No-show upheld",
  "no_show lift": "No-show claim lifted",
};

/** What to say of an account a report was about that isn't there any more. */
export function goneWords(resolution: string | null): string {
  return resolution?.startsWith("underage: ")
    ? "The account was closed as under age and has since been erased."
    : "The account has since been erased.";
}

/**
 * A stored "decision: note" as a sentence. Staff who don't work safety are given
 * the decision alone.
 */
export function resolutionWords(resolution: string): string {
  if (Object.hasOwn(decisions, resolution)) return decisions[resolution]!;
  const at = resolution.indexOf(": ");
  const decision = resolution.slice(0, at);
  return at > 0 && Object.hasOwn(decisions, decision)
    ? `${decisions[decision]}: ${resolution.slice(at + 2)}`
    : resolution;
}

/** A call for help or a missed check-in, open or closed (`incident_record`). */
export type IncidentRecord = {
  checkin_id: string;
  date_id: string;
  reason: string | null;
  priority: Priority;
  opened_at: string;
  resolved_at: string | null;
  outcome: string | null;
  /** Left out for staff who don't work safety. */
  note?: string | null;
  handled_by: string | null;
  member: Person | null;
  other: Person | null;
  venue_name: string | null;
  starts_at: string | null;
};

export function outcomeWords(outcome: string | null): string {
  if (!outcome) return "Still open";
  const known: Record<string, string> = {
    safe: "Safe",
    unreachable: "Couldn't be reached",
    police: "Police or emergency services called",
  };
  return Object.hasOwn(known, outcome) ? known[outcome]! : words(outcome);
}

/** A date lasts an evening: what comes later than this was not said during it. */
const DATE_MS = 4 * 60 * 60 * 1000;

/** When help was asked for, against the time of the date. */
export function helpWords(openedAt: string, startsAt: string | null): string {
  const said = "They pressed “Get help now”";
  if (!startsAt) return `${said}.`;
  const after = new Date(openedAt).getTime() - new Date(startsAt).getTime();
  if (after < 0) return `${said} before the date's start time.`;
  return after <= DATE_MS ? `${said} during the date.` : `${said} after the date.`;
}

/** "Starts" for a time still to come, so nobody assumes the two are together. */
export function startsWords(startsAt: string, now: Date = new Date()): string {
  return new Date(startsAt).getTime() > now.getTime() ? "Starts" : "Started";
}

/** Who has a report or incident, as its badge says it. */
export function holderWords(
  item: { id: string; assigned_to: string | null },
  viewerId: string,
  holders: Record<string, string>,
): string {
  if (item.assigned_to === viewerId) return "You're on it";
  return Object.hasOwn(holders, item.id) ? `${holders[item.id]} is on it` : "Someone is on it";
}
