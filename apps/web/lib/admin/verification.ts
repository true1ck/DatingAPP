/**
 * Identity checks by video call (`admin_verification_queue` and
 * `admin_verify_member`, supabase/migrations/0023_sign_in_hardening.sql).
 * No picture of an ID and no full ID number is ever taken: only the date of
 * birth, the kind of ID, its last four characters and the gender shown on it.
 */
import { errorText, type ErrorTable } from "../errors.ts";
import { formatClock } from "../format.ts";
import type { Claim } from "./review.ts";

export type QueueCheck = {
  verification_id: string;
  user_id: string;
  /** Usually not asked for yet: names come after verification. */
  first_name: string | null;
  phone_e164: string | null;
  provider: string;
  step: string;
  /** Null once the picture has been deleted, 30 days after it was taken. */
  selfie_path: string | null;
  /** Which try of the day this is, out of three. */
  attempts: number;
  failure_reason: string | null;
  waiting_since: string;
  /** Calls nobody answered. A missed call is not one of their tries. */
  missed_calls: number;
  last_call_at: string | null;
  /** The latest note left with a missed call, and who left it. */
  call_note: string | null;
  call_note_by: string | null;
  /** Who is calling them now. */
  claim: Claim;
  /** When calls are made, "10:00-20:00" in India. */
  call_window: string;
};

/** The staff home counts a check as late after this long. */
export const OVERDUE_HOURS = 48;

export function isLate(waitingSince: string, now: Date = new Date()): boolean {
  return now.getTime() - new Date(waitingSince).getTime() > OVERDUE_HOURS * 3_600_000;
}

export const docKinds = [
  { value: "aadhaar", label: "Aadhaar" },
  { value: "pan", label: "PAN card" },
  { value: "passport", label: "Passport" },
  { value: "driving_licence", label: "Driving licence" },
  { value: "voter_id", label: "Voter ID" },
] as const;

const indian = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" });

/** "10 AM and 8 PM" from "10:00-20:00". */
export function callHours(window: string): string {
  const [from = "", to = ""] = window.split("-");
  return `${formatClock(from)} and ${formatClock(to)}`;
}

/** The date in India, as `yyyy-mm-dd`: the day the database judges ages by. */
export function indianDate(now: Date = new Date()): string {
  return indian.format(now);
}

/** A real calendar date from 1900 to `today`, as a date input sends it. */
export function isBirthDate(value: string, today: string): boolean {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return false;
  const [year, month, day] = [Number(match[1]), Number(match[2]), Number(match[3])];
  const date = new Date(Date.UTC(year, month - 1, day));
  const real = date.getUTCMonth() === month - 1 && date.getUTCDate() === day;
  return real && value >= "1900-01-01" && value <= today;
}

/** Whole years between a date of birth and today. */
export function ageOn(dob: string, today: string): number {
  const years = Number(today.slice(0, 4)) - Number(dob.slice(0, 4));
  return today.slice(5) < dob.slice(5) ? years - 1 : years;
}

/**
 * The database's rule: born after "today minus `minAge` years". Like Postgres,
 * 29 February falls back to the 28th in a year that has none, so someone born
 * on 1 March is still a day short on that date.
 */
export function underAge(dob: string, today: string, minAge: number): boolean {
  const year = Number(today.slice(0, 4)) - minAge;
  const month = Number(today.slice(5, 7));
  const last = new Date(Date.UTC(year, month, 0)).getUTCDate();
  const day = Math.min(Number(today.slice(8, 10)), last);
  const oldestEnough = `${year}-${today.slice(5, 7)}-${String(day).padStart(2, "0")}`;
  return dob > oldestEnough;
}

/** What `admin_verify_member` takes, apart from which check. */
export type Decision = {
  decision: "pass" | "fail";
  dob?: string;
  legal_name?: string;
  doc_kind?: string;
  doc_last4?: string;
  face_matches?: boolean;
  reason?: string;
  doc_gender?: "woman" | "man";
};

export type Read =
  | { ok: true; args: Decision }
  /** `field` is the input to mark as wrong. */
  | { ok: false; code: string; field: string; age?: number };

const text = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

/**
 * Reads the date of birth, and what to do if it makes them under age: the
 * account is closed whichever button was pressed, so that needs its own tick
 * and nothing else from the form is sent.
 */
function birth(
  data: FormData,
  today: string,
  minAge: number,
  decision: Decision["decision"],
): { settled: Read } | { settled: null; dob: string | undefined } {
  const dob = text(data, "dob");
  if (dob && !isBirthDate(dob, today)) {
    return { settled: { ok: false, code: "dob_required", field: "dob" } };
  }
  if (dob && underAge(dob, today, minAge)) {
    if (data.get("confirm_underage") !== "yes") {
      const age = ageOn(dob, today);
      return {
        settled: { ok: false, code: "confirm_underage", field: "confirm_underage", age },
      };
    }
    return { settled: { ok: true, args: { decision, dob } } };
  }
  return { settled: null, dob: dob || undefined };
}

/** A pass, checked here too so that a whole ID number is never sent on. */
export function readPass(data: FormData, today: string, minAge: number): Read {
  const born = birth(data, today, minAge, "pass");
  if (born.settled) return born.settled;
  if (!born.dob) return { ok: false, code: "dob_required", field: "dob" };
  const docKind = text(data, "doc_kind");
  if (!docKinds.some((k) => k.value === docKind)) {
    return { ok: false, code: "doc_required", field: "doc_kind" };
  }
  const last4 = text(data, "doc_last4");
  if (!/^[A-Za-z0-9]{4}$/.test(last4)) {
    return { ok: false, code: "last4_only", field: "doc_last4" };
  }
  if (data.get("face_matches") !== "yes") {
    return { ok: false, code: "face_required", field: "face_matches" };
  }
  const name = text(data, "legal_name");
  // An ID number typed here would be kept in full.
  if (/\p{Nd}/u.test(name)) return { ok: false, code: "name_digits", field: "legal_name" };
  // Compared with what they give on their profile; anything else is left out.
  const gender = text(data, "doc_gender");
  return {
    ok: true,
    args: {
      decision: "pass",
      dob: born.dob,
      doc_kind: docKind,
      doc_last4: last4.toUpperCase(),
      face_matches: true,
      ...(name ? { legal_name: name.slice(0, 120) } : {}),
      ...(gender === "woman" || gender === "man" ? { doc_gender: gender } : {}),
    },
  };
}

export function readFail(data: FormData, today: string, minAge: number): Read {
  const born = birth(data, today, minAge, "fail");
  if (born.settled) return born.settled;
  const reason = text(data, "reason");
  if (reason.length < 5 || reason.length > 500) {
    return { ok: false, code: "reason_required", field: "reason" };
  }
  return {
    ok: true,
    args: {
      decision: "fail",
      reason,
      ...(born.dob ? { dob: born.dob } : {}),
      ...(data.get("face_differs") === "yes" ? { face_matches: false } : {}),
    },
  };
}

const messages: ErrorTable = {
  dob_required: "Enter the date of birth on the ID.",
  doc_required: "Choose the kind of ID.",
  last4_only: "Enter only the last four characters of the ID number, never the whole number.",
  face_required: "Tick that the face matches, or fail the check.",
  reason_required: "Say why, in 5 to 500 characters.",
  not_pending: "This check isn't waiting for a call any more. Someone else may have decided it.",
  not_allowed: "Your role can't do this, or it is your own check.",
  too_long: "Keep the note under 500 characters.",
  name_digits: "A name has no digits. Never write an ID number there.",
  id_number:
    "That looks like a whole ID number. Leave it out: only the last four characters are kept.",
  already_claimed: "A colleague is calling this person. Take it over only if they aren't.",
  just_recorded: "A missed call was recorded a moment ago. Reload to see it.",
};

export function verificationError(code: unknown, age?: number): string | null {
  if (code === "confirm_underage") {
    return (
      `That date of birth makes them ${age ?? "too young"}. Saving it closes their account. ` +
      "Check the date, then tick the box under it to go ahead."
    );
  }
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  missed: "Missed call noted. They keep their place in the list.",
  claimed: "Yours for half an hour. Others can see that you're calling.",
  passed: "Passed. Their identity is verified and they can carry on in the app.",
  failed: "Failed. The app tells them the check didn't pass, and they can try again.",
  removed:
    "Under age. Their account is closed and is being erased, and their number is blocked for 90 days. If the date was a mistake, an owner can lift the block under Safety, then Bans and appeals.",
};

export function verificationNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
