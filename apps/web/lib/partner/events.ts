/**
 * A host's events: the form, the groups and the words. The limits mirror
 * `partner_event_save` (0025_events.sql), which checks them again.
 */
import { errorText, type ErrorTable } from "../errors.ts";
import { ageWords, balanceWords, eventWhen, priceWords } from "../events.ts";
import { formatTime } from "../format.ts";
import type { Guest, PartnerEvent } from "../rpc/partners.ts";

export const MAX_DAYS_AHEAD = 180;
export const MAX_PRICE_RUPEES = 10_000;
/** Used when the configured joining age can't be read. */
export const DEFAULT_MIN_AGE = 21;

// ---------------------------------------------------------------------------
// The form
// ---------------------------------------------------------------------------

const day = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" });
const clock = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Asia/Kolkata",
  hour: "2-digit",
  minute: "2-digit",
  hourCycle: "h23",
});

/** Today in India, as YYYY-MM-DD. */
export function today(now: Date = new Date()): string {
  return day.format(now);
}

export function latestDay(now: Date = new Date()): string {
  return day.format(new Date(now.getTime() + MAX_DAYS_AHEAD * 86_400_000));
}

export type FormValues = {
  title: string;
  description: string;
  date: string;
  start: string;
  end: string;
  venue_id: string;
  capacity: string;
  age_min: string;
  age_max: string;
  women_share: string;
  price: string;
};

/** The event as the host is writing it: a live one with its unapproved change applied. */
export function draftOf(event: PartnerEvent): PartnerEvent {
  return event.change ? { ...event, ...event.change, status: event.status } : event;
}

/** What the inputs start with: a new event, or the stored one in Indian time. */
export function formValues(stored?: PartnerEvent): FormValues {
  const event = stored ? draftOf(stored) : undefined;
  if (!event) {
    return {
      title: "",
      description: "",
      date: "",
      start: "",
      end: "",
      venue_id: "",
      capacity: "",
      age_min: "",
      age_max: "",
      women_share: "50",
      price: "0",
    };
  }
  const number = (value: number | null) => (value === null ? "" : String(value));
  return {
    title: event.title,
    description: event.description ?? "",
    date: day.format(new Date(event.starts_at)),
    start: clock.format(new Date(event.starts_at)),
    end: clock.format(new Date(event.ends_at)),
    venue_id: event.venue_id ?? "",
    capacity: String(event.capacity),
    age_min: number(event.age_min),
    age_max: number(event.age_max),
    women_share:
      event.target_women_share === null
        ? ""
        : String(Math.round(event.target_women_share * 1000) / 10),
    price: String(event.price_paise / 100),
  };
}

/** Which input each of the database's field names belongs to. */
const INPUTS: Readonly<Record<string, string[]>> = {
  starts_at: ["date", "start"],
  ends_at: ["end"],
  target_women_share: ["women_share"],
  price_paise: ["price"],
  image_path: ["photo"],
};

const fieldHelp = (minAge: number): Readonly<Record<string, string>> => ({
  title: "Title: 3 to 80 characters.",
  description: "Description: up to 2000 characters.",
  starts_at: `Date and start: in the future, at most ${MAX_DAYS_AHEAD} days from now.`,
  ends_at: "End: after the start, within 24 hours.",
  venue_id: "Café: pick one from the list.",
  capacity: "Places: 2 to 1000, and not fewer than are already going.",
  age_min: `Youngest age: ${minAge} to 99, or empty. Nobody under ${minAge} can join Mila.`,
  age_max: `Oldest age: ${minAge} to 99 and not under the youngest, or empty.`,
  target_women_share: "Share for women: a number from 0 to 100, or empty for no rule.",
  price_paise: `Price: rupees from 0 to ${MAX_PRICE_RUPEES.toLocaleString("en-IN")}, or empty if it's free.`,
  image_path: "Picture: a JPEG, PNG or WebP file under 8 MB.",
});

export function eventProblems(
  fields: string[],
  minAge: number = DEFAULT_MIN_AGE,
): { problems: string[]; inputs: string[] } {
  const unique = [...new Set(fields)];
  const help = fieldHelp(minAge);
  return {
    problems: unique.map((f) => (Object.hasOwn(help, f) ? help[f]! : f)),
    inputs: unique.flatMap((f) => (Object.hasOwn(INPUTS, f) ? INPUTS[f]! : [f])),
  };
}

const read = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

const whole = (value: string) => (/^\d{1,5}$/.test(value) ? Number(value) : NaN);

/**
 * No price or share is longer than this. A longer value is refused as it stands:
 * the patterns below take far longer than its length to fail on a long run of
 * spaces, and the server does one thing at a time.
 */
const MAX_TYPED = 40;

/** "₹1,500", "Rs. 200", "200/-" and "free", as prices are written here, in plain digits. */
export function plainRupees(text: string): string {
  if (text.length > MAX_TYPED) return text;
  const bare = text
    .replace(/^(₹|rs\.?|inr)\s*/i, "")
    .replace(/\s*(\/-|\/=|rupees)$/i, "")
    .trim();
  if (/^free$/i.test(bare)) return "0";
  // Commas only where they group digits: "1,000" and "1,00,000", never "1,5".
  return /^\d{1,3}(,\d{2,3})*,\d{3}(\.\d+)?$/.test(bare) ? bare.replaceAll(",", "") : bare;
}

/** "50%" and "50 percent" are 50. */
export const plainPercent = (text: string): string =>
  text.length > MAX_TYPED ? text : text.replace(/\s*(%|percent)$/i, "");

/**
 * The keys `partner_event_save` takes, from the form. `wrong` names the database
 * fields that can already be told apart as wrong. An end that isn't after the
 * start is on the next day.
 */
export function eventFromForm(
  data: FormData,
  {
    submit,
    now = new Date(),
    minAge = DEFAULT_MIN_AGE,
  }: { submit: boolean; now?: Date; minAge?: number },
): { event: Record<string, string | number | null>; wrong: string[] } {
  const wrong: string[] = [];
  const title = read(data, "title");
  // Textareas send CRLF; the limit counts a line break once.
  const description = read(data, "description").replaceAll("\r\n", "\n");
  if (title.length < 3 || title.length > 80) wrong.push("title");
  if (description.length > 2000) wrong.push("description");

  const date = read(data, "date");
  const start = read(data, "start").slice(0, 5);
  const end = read(data, "end").slice(0, 5);
  const at = (on: string, time: string) =>
    /^\d{4}-\d{2}-\d{2}$/.test(on) && /^([01]\d|2[0-3]):[0-5]\d$/.test(time)
      ? Date.parse(`${on}T${time}:00+05:30`)
      : NaN;
  const starts = at(date, start);
  let ends = at(date, end);
  if (ends <= starts) ends += 86_400_000;
  if (!(starts > now.getTime() && starts <= now.getTime() + MAX_DAYS_AHEAD * 86_400_000)) {
    wrong.push("starts_at");
  }
  // The same time twice would be a whole day, which nobody means.
  if (Number.isNaN(ends) || end === start) wrong.push("ends_at");

  const venue = read(data, "venue_id");
  if (submit && !venue) wrong.push("venue_id");

  const capacity = whole(read(data, "capacity"));
  if (!(capacity >= 2 && capacity <= 1000)) wrong.push("capacity");

  const age = (name: "age_min" | "age_max") => {
    const text = read(data, name);
    if (!text) return null;
    const value = whole(text);
    if (!(value >= minAge && value <= 99)) wrong.push(name);
    return value;
  };
  const ageMin = age("age_min");
  const ageMax = age("age_max");
  if (ageMin !== null && ageMax !== null && ageMax < ageMin) wrong.push("age_max");

  const percent = plainPercent(read(data, "women_share"));
  let share: number | null = null;
  if (percent) {
    if (/^\d{1,3}(\.\d)?$/.test(percent) && Number(percent) <= 100) {
      share = Math.round(Number(percent) * 10) / 1000;
    } else {
      wrong.push("target_women_share");
    }
  }

  const rupeesText = plainRupees(read(data, "price")) || "0";
  let price = 0;
  if (/^\d{1,5}(\.\d{1,2})?$/.test(rupeesText) && Number(rupeesText) <= MAX_PRICE_RUPEES) {
    price = Math.round(Number(rupeesText) * 100);
  } else {
    wrong.push("price_paise");
  }

  const iso = (ms: number) => (Number.isNaN(ms) ? null : new Date(ms).toISOString());
  return {
    event: {
      title,
      description,
      starts_at: iso(starts),
      ends_at: iso(ends),
      venue_id: venue || null,
      capacity: Number.isNaN(capacity) ? null : capacity,
      age_min: ageMin,
      age_max: ageMax,
      target_women_share: share,
      price_paise: price,
    },
    wrong: [...new Set(wrong)],
  };
}

// ---------------------------------------------------------------------------
// The list
// ---------------------------------------------------------------------------

/** Staff asked for changes: to a draft, or to the change to a live event. */
export function needsChanges(
  event: Pick<PartnerEvent, "status" | "review_note" | "change">,
): boolean {
  return (
    Boolean(event.review_note) && (event.status === "draft" || event.change?.status === "draft")
  );
}

export type State = { label: string; tone: "urgent" | "warn" | "quiet" | "strong" };

export function eventState(event: Pick<PartnerEvent, "status" | "review_note">): State {
  if (event.status === "draft" && event.review_note) {
    return { label: "Needs changes", tone: "urgent" };
  }
  switch (event.status) {
    case "draft":
      return { label: "Draft", tone: "quiet" };
    case "waiting_approval":
      return { label: "Waiting for approval", tone: "warn" };
    case "live":
      return { label: "Live", tone: "strong" };
    case "past":
      return { label: "Past", tone: "quiet" };
    case "cancelled":
      return { label: "Cancelled", tone: "quiet" };
  }
}

/** Where a change to a live event has got to, or null when there is none. */
export function changeState(event: Pick<PartnerEvent, "change" | "review_note">): State | null {
  if (!event.change) return null;
  if (event.change.status === "waiting_approval") {
    return { label: "Change waiting for approval", tone: "warn" };
  }
  return event.review_note
    ? { label: "Change needs work", tone: "urgent" }
    : { label: "Change not sent", tone: "quiet" };
}

/** What a change to a live event would alter, as it would read. */
export function changedTerms(event: PartnerEvent): [string, string][] {
  if (!event.change) return [];
  const next = draftOf(event);
  const rows: [string, (e: PartnerEvent) => string][] = [
    ["Title", (e) => e.title],
    ["Description", (e) => e.description ?? "None"],
    ["When", (e) => eventWhen(e.starts_at, e.ends_at)],
    ["Where", (e) => e.venue_name ?? "No café"],
    ["Places", (e) => String(e.capacity)],
    ["Ages", (e) => ageWords(e.age_min, e.age_max)],
    ["Kept for women", (e) => balanceWords(e.target_women_share)],
    ["Price", (e) => priceWords(e.price_paise)],
  ];
  const changed = rows
    .filter(([, read]) => read(next) !== read(event))
    .map(([label, read]): [string, string] => [label, read(next)]);
  if (next.image_path !== event.image_path) {
    changed.push(["Picture", next.image_path ? "A new picture" : "No picture"]);
  }
  return changed;
}

/**
 * Editable until it is cancelled. A live event stays editable until it starts;
 * what changes then waits for approval.
 */
export function isEditable(
  event: Pick<PartnerEvent, "status" | "starts_at">,
  now: Date = new Date(),
): boolean {
  if (event.status === "live") return new Date(event.starts_at) > now;
  return event.status === "draft" || event.status === "waiting_approval";
}

export function isCancellable(
  event: Pick<PartnerEvent, "status" | "ends_at">,
  now: Date = new Date(),
): boolean {
  return event.status !== "cancelled" && new Date(event.ends_at) > now;
}

export type EventGroup = { key: string; title: string; events: PartnerEvent[] };

/** What needs the host first, then what is coming, then what is over. */
export function groupEvents(events: PartnerEvent[]): EventGroup[] {
  const soonest = (list: PartnerEvent[]) =>
    [...list].sort((a, b) => Date.parse(a.starts_at) - Date.parse(b.starts_at));
  const by = (test: (event: PartnerEvent) => boolean) => events.filter(test);
  return [
    { key: "changes", title: "Needs changes", events: soonest(by(needsChanges)) },
    {
      key: "draft",
      title: "Drafts",
      events: soonest(by((e) => e.status === "draft" && !e.review_note)),
    },
    {
      key: "waiting",
      title: "Waiting for approval",
      events: soonest(by((e) => e.status === "waiting_approval")),
    },
    {
      key: "live",
      title: "Live",
      events: soonest(by((e) => e.status === "live" && !needsChanges(e))),
    },
    // Newest first, as the database sends them.
    { key: "past", title: "Past", events: by((e) => e.status === "past") },
    { key: "cancelled", title: "Cancelled", events: by((e) => e.status === "cancelled") },
  ].filter((group) => group.events.length > 0);
}

// ---------------------------------------------------------------------------
// One event and its guests
// ---------------------------------------------------------------------------

/** The split is only sent once five are going. */
export function splitWords(counts: PartnerEvent["counts"]): string {
  if (counts.women === null || counts.men === null) return "Shown once 5 people are going";
  const other = counts.nonbinary ? `, ${counts.nonbinary} non-binary` : "";
  return `${counts.women} ${counts.women === 1 ? "woman" : "women"}, ${counts.men} ${counts.men === 1 ? "man" : "men"}${other}`;
}

export function picksWords(picks: PartnerEvent["picks"]): string {
  if (!picks) return "Shown once picks close, two days after the event";
  const made = `${picks.made} ${picks.made === 1 ? "guest" : "guests"} made picks`;
  return picks.mutual === null
    ? `${made}. Mutual picks are hidden when fewer than 5 checked in`
    : `${made}; ${picks.mutual} mutual`;
}

/** "Priya S." */
export function guestName(guest: Pick<Guest, "first_name" | "initial">): string {
  return guest.initial ? `${guest.first_name} ${guest.initial}.` : guest.first_name;
}

export type Door =
  | { state: "open" }
  | { state: "early"; opens: string }
  | { state: "over" }
  | { state: "not_live" };

/** Check-in runs from two hours before the start until the end, approved events only. */
export function doorState(
  event: Pick<PartnerEvent, "status" | "starts_at" | "ends_at">,
  now: Date = new Date(),
): Door {
  if (event.status === "past") return { state: "over" };
  if (event.status !== "live") return { state: "not_live" };
  if (now.getTime() >= Date.parse(event.ends_at)) return { state: "over" };
  const opens = new Date(Date.parse(event.starts_at) - 2 * 3_600_000);
  return now < opens ? { state: "early", opens: formatTime(opens.toISOString()) } : { state: "open" };
}

// ---------------------------------------------------------------------------
// Words for what went wrong and what happened
// ---------------------------------------------------------------------------

const errors: ErrorTable = {
  not_found: "That event doesn't exist.",
  not_allowed: "Your partner account can't do this. Sign in again.",
  invalid_event: "Check the marked fields.",
  not_editable: "This event can't be changed any more. Cancel it and make a new one.",
  contains_contact_details: "Leave phone numbers, links and handles out of the title and description.",
  too_many: "You have 20 events waiting. Finish or cancel one first.",
  reason_required: "Say why, in 3 to 300 characters.",
  photo_failed: "The draft is saved, but the picture didn't upload. Choose the picture again.",
};

export function partnerEventError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Record<string, string> = {
  draft: "Saved as a draft. Members can't see it until you send it and we approve it.",
  submitted: "Sent for approval. We look at it before members see it.",
  cancelled:
    "Event cancelled and its invite links stopped. Guests are being sent a notification, or a text if that can't reach them.",
  applied: "Saved. Nothing is waiting for approval: members see the event as shown here.",
  change_saved: "Change saved but not sent. Members see the event as it was.",
  change_sent: "Change sent for approval. Members see the event as it was until we approve it.",
  dropped: "Change dropped. The event stays as members see it now.",
  code: "Invite link made.",
};

export function partnerEventNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}

/** What became of a save: a live event's change waits, or nothing needed to. */
export function savedAs(event: Pick<PartnerEvent, "status" | "change">, submit: boolean): string {
  if (event.status !== "live") return submit ? "submitted" : "draft";
  if (!event.change) return "applied";
  return event.change.status === "waiting_approval" ? "change_sent" : "change_saved";
}
