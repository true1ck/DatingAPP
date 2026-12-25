/** A café's first dates (`partner_dates`, `partner_slot_cancel`). */
import { errorText, type ErrorTable } from "../errors.ts";
import { eventWhen } from "../events.ts";
import { formatDate, formatTime } from "../format.ts";

export type CafeTime = {
  slot_id: string;
  venue: string;
  starts_at: string;
  /** Two first names for each date booked. */
  booked: string[][];
  being_booked: number;
};

export type CafeDates = { venues: { name: string; menu: string | null }[]; times: CafeTime[] };

/** A date the café can still speak about (`partner_attendance`). */
export type AttendanceDate = {
  date_id: string;
  venue: string;
  starts_at: string;
  /** In the order `partner_attendance_set` takes them. */
  people: { first_name: string | null; came: boolean | null }[];
};

/** "Saturday 2 January, 7:00 PM" */
export function timeWords(time: Pick<CafeTime, "starts_at">): string {
  return `${formatDate(time.starts_at)}, ${formatTime(time.starts_at)}`;
}

/** What is on a time: who is coming, or that nobody has it yet. */
export function onIt(time: Pick<CafeTime, "booked" | "being_booked">): string {
  const coming = time.booked.map((names) => names.join(" and ")).join("; ");
  // "Asha and Ravi · being booked" would read as though they weren't confirmed.
  const others = coming ? `and ${time.being_booked} more being booked` : "being booked";
  return [coming || null, time.being_booked > 0 ? others : null].filter(Boolean).join(" · ") || "Open";
}

/** Tables to hold, apart from times that are only on offer. */
export function splitTimes(times: CafeTime[]): { booked: CafeTime[]; open: CafeTime[] } {
  return {
    booked: times.filter((t) => t.booked.length > 0),
    open: times.filter((t) => t.booked.length === 0),
  };
}

const zone = "Asia/Kolkata";
const dayFormat = new Intl.DateTimeFormat("en-CA", { timeZone: zone });

/** The Indian date of a moment, as a date input writes it. */
export function indianDate(at: Date | string): string {
  return dayFormat.format(new Date(at));
}

/** The booked first dates of the next week, soonest first, and whether each is today. */
export function comingTables(times: CafeTime[], now: Date = new Date()): (CafeTime & { today: boolean })[] {
  const until = now.getTime() + 7 * 24 * 60 * 60 * 1000;
  return splitTimes(times)
    .booked.filter((t) => new Date(t.starts_at).getTime() < until)
    .map((t) => ({ ...t, today: indianDate(t.starts_at) === indianDate(now) }));
}

/** What closing days did, from the counts `partner_days_close` returns. */
export function closedWords(times: number, moved: number, events = 0): string {
  if (times === 0 && events === 0) return "There was nothing to take off on those days.";
  const told =
    events === 0
      ? null
      : `${events === 1 ? "Another host's event takes" : `${events} events by other hosts take`} no new names: the host and Mila have been told.`;
  if (times === 0) return told!;
  const off = `${times} ${times === 1 ? "time is" : "times are"} off the list.`;
  const who =
    moved === 0
      ? "Nobody was booked on them."
      : `${moved === 1 ? "One date was" : `${moved} dates were`} on them: those people have been told and offered other times.`;
  return [off, who, told].filter(Boolean).join(" ");
}

const counted = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;

/** An event at one of the café's places on a day asked about. */
export type DayEvent = {
  event_id: string;
  title: string;
  host: string;
  venue: string;
  starts_at: string;
  ends_at: string;
  /** The café's own, which closing leaves alone. */
  own: boolean;
};

/** What `partner_days_preview` found on the days asked about. */
export type DaysHeld = { times: number; booked: number; being_booked: number; events?: DayEvent[] };

/** Whether closing those days would change anything. */
export function closesAnything(held: DaysHeld): boolean {
  return held.times > 0 || (held.events ?? []).some((e) => !e.own);
}

/** What closing those days will do, said before it is done. */
export function closingWords(held: DaysHeld, first: string, last: string): string[] {
  const day = (value: string) => formatDate(`${value}T12:00:00+05:30`);
  const days = first === last ? day(first) : `${day(first)} to ${day(last)}`;
  const events = (held.events ?? []).map((e) =>
    e.own
      ? `Your own event “${e.title}” (${eventWhen(e.starts_at, e.ends_at)}) stays as it is. If it can't go ahead, cancel it under Events.`
      : `“${e.title}” by ${e.host} is listed at ${e.venue} (${eventWhen(e.starts_at, e.ends_at)}). Closing doesn't cancel it: it takes no new names, and we tell its host and Mila, who cancel it or let it go on.`,
  );
  if (held.times === 0) {
    return [
      `No first-date times are on those days: ${days}.`,
      ...events,
      "If you close the wrong days, write to us.",
    ];
  }
  return [
    `This takes off ${counted(held.times, "time")}: ${days}.`,
    held.booked === 0
      ? "No booked dates are on them."
      : `${counted(held.booked, "booked date")} will be cancelled at those times. Everyone on them is told, refunded what they paid and offered another time.`,
    held.being_booked === 0
      ? null
      : `${counted(held.being_booked, "date")} still being booked will lose the time too.`,
    ...events,
    "You can't undo this: a time taken off doesn't come back. If you close the wrong days, write to us.",
  ].filter((line) => line !== null);
}

/** What taking one time off will do. */
export function takeOffWords(time: Pick<CafeTime, "booked" | "being_booked">): string {
  const booked = time.booked.length;
  const on = [
    booked > 0 ? counted(booked, "booked date") : null,
    time.being_booked > 0 ? `${counted(time.being_booked, "date")} still being booked` : null,
  ]
    .filter(Boolean)
    .join(" and ");
  const what = on
    ? `The time is taken off, with ${on} on it. Everyone on it is told, refunded what they paid and offered other times.`
    : "Nobody is on this time. It comes off the list.";
  return `${what} You can't undo this: if you press it by mistake, write to us.`;
}

const errors: ErrorTable = {
  invalid_days: "Choose the first and last day, from today on, at most 31 days.",
  not_found: "That time isn't there any more.",
  reason_required: "Say why, in 5 to 500 characters.",
  too_late: "That time has already started. Ring us instead.",
  attendance_closed: "That date can't be recorded any more. Ring us instead.",
  not_allowed: "Your partner account can't do this. Sign in again.",
};

export function datesError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Readonly<Record<string, string>> = {
  attendance: "Saved. Thank you.",
  removed: "That time is off the list. Nobody was booked on it.",
  moved: "That time is off the list. The people on it have been told and offered other times.",
};

export function datesNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
