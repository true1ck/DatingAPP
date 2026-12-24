/** A café's first dates (`partner_dates`, `partner_slot_cancel`). */
import { errorText, type ErrorTable } from "../errors.ts";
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

/** "Saturday 2 January, 7:00 PM" */
export function timeWords(time: Pick<CafeTime, "starts_at">): string {
  return `${formatDate(time.starts_at)}, ${formatTime(time.starts_at)}`;
}

/** What is on a time: who is coming, or that nobody has it yet. */
export function onIt(time: Pick<CafeTime, "booked" | "being_booked">): string {
  const coming = time.booked.map((names) => names.join(" and ")).join("; ");
  const asked = time.being_booked > 0 ? "being booked" : null;
  return [coming || null, asked].filter(Boolean).join(" · ") || "Open";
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
export function closedWords(times: number, moved: number): string {
  if (times === 0) return "There was nothing to take off on those days.";
  const off = `${times} ${times === 1 ? "time is" : "times are"} off the list.`;
  if (moved === 0) return `${off} Nobody was booked on them.`;
  return `${off} ${moved === 1 ? "One date was" : `${moved} dates were`} on them: those people have been told and offered other times.`;
}

const errors: ErrorTable = {
  invalid_days: "Choose the first and last day, from today on, at most 31 days.",
  not_found: "That time isn't there any more.",
  reason_required: "Say why, in 5 to 500 characters.",
  too_late: "That time has already started. Ring us instead.",
  not_allowed: "Your partner account can't do this. Sign in again.",
};

export function datesError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Readonly<Record<string, string>> = {
  removed: "That time is off the list. Nobody was booked on it.",
  moved: "That time is off the list. The people on it have been told and offered other times.",
};

export function datesNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
