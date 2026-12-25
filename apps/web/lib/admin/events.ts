/** Words for the events staff approve (docs/api.md, section 11). */
import { errorText, type ErrorTable } from "../errors.ts";
import { formatDateTime } from "../format.ts";
import type { WaitingEvent } from "../rpc/partners.ts";

const errors: ErrorTable = {
  not_pending:
    "That event isn't waiting any more: it was decided, taken back or cancelled, or its time has passed.",
  note_required: "Say what needs to change, in 5 to 500 characters.",
  invalid_decision: "Approve it or ask for changes.",
  partner_not_vetted: "Finish vetting this host before approving their events.",
  not_editable: "Only a live event that hasn't ended can be cancelled.",
  reason_required: "Say why, in 3 to 300 characters. The host reads it.",
  not_open: "This event is over or cancelled, so its words can't be changed.",
  change_waiting: "The host has a change waiting. Decide that first.",
  invalid_title: "Give it a title of 3 to 80 characters.",
  too_long: "Keep the description under 2000 characters.",
  contains_contact_details: "Events can't carry contact details or links.",
  not_found: "There is no such event.",
  venue_shut: "The café isn't taking events then. Get its yes first, or send it back.",
};

export function eventError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Record<string, string> = {
  approved: "Approved. Members in that city can see it now.",
  returned: "Sent back. The host sees your note and can send it again.",
  change_approved:
    "Change approved. Members see it now, and guests are told if the time, place or price moved.",
  change_refused: "Change refused. The event stays as members see it, and the host reads your note.",
  cancelled: "Event cancelled. The guests and the host are told.",
  edited: "Saved. Members see the new words now.",
  names_open: "It takes names again. The host is told.",
  cafe_agreed: "Noted that the café agrees. It can be approved now.",
};

export function eventNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}

const fields: Record<string, string> = {
  title: "name",
  description: "description",
  venue_id: "café",
  starts_at: "start time",
  ends_at: "end time",
  capacity: "places",
  age_min: "youngest age",
  age_max: "oldest age",
  target_women_share: "places kept for women",
  price_paise: "price",
  image_path: "picture",
};

/** "Sat 2 Jan, 11:00 AM (1 of 2 taken); …", or null when there are none. */
export function firstDateWords(times: WaitingEvent["first_dates"]): string | null {
  if (!times?.length) return null;
  return times
    .map((t) => `${formatDateTime(t.starts_at)} (${t.booked === 0 ? "none" : `${t.booked} of ${t.capacity}`} taken)`)
    .join("; ");
}

/** "name and start time", from the column names a change differs in. */
export function changedWords(changed: string[] | null): string {
  const names = (changed ?? []).filter((c) => Object.hasOwn(fields, c)).map((c) => fields[c]!);
  if (names.length === 0) return "nothing members would see";
  const last = names.pop()!;
  return names.length > 0 ? `${names.join(", ")} and ${last}` : last;
}

/** A live or past event as staff list it (`admin_events`, `admin_events_past`). */
export type EventSummary = {
  event_id: string;
  title: string;
  city_code: string;
  host: { id: string; name: string };
  venue_name: string;
  starts_at: string;
  ends_at: string;
  capacity: number;
  going: number;
  is_test: boolean;
  /** Live events only. */
  waitlisted?: number;
  change_waiting?: boolean;
  venue_shut?: boolean;
  /** Past and cancelled events only. */
  checked_in?: number;
  cancelled_at?: string | null;
  cancel_reason?: string | null;
};

export type Guest = {
  user_id: string;
  first_name: string | null;
  gender: string | null;
  age: number | null;
  phone_e164: string | null;
  status: string;
  checked_in_at: string | null;
  reserved_at: string;
  suspended: boolean;
};

const guestStates: Record<string, string> = {
  going: "Going",
  waitlisted: "Waiting for a place",
  cancelled: "Gave up their place",
};

export function guestWords(status: string): string {
  return Object.hasOwn(guestStates, status) ? guestStates[status]! : status.replaceAll("_", " ");
}

/** "Cancelled" or "Over", for an event that is no longer live. */
export function endedWords(event: Pick<EventSummary, "cancelled_at">): string {
  return event.cancelled_at ? "Cancelled" : "Over";
}

/** What a waiting event was sent back for before (`admin_events_queue`). */
export type SentBack = { history: { at: string; note: string | null }[] };
