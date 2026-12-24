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

const errors: ErrorTable = {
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
