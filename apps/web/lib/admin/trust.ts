/**
 * Later selfie checks, banned faces, late cancellations and how long profiles
 * wait (supabase/migrations/0270 to 0275).
 */
import { errorText, type ErrorTable } from "../errors.ts";

export type SelfieReason = "yearly" | "photos" | "did_not_match" | "staff";

/** `admin_selfie_checks`. */
export type SelfieQueue = {
  waiting: {
    check_id: string;
    user_id: string;
    first_name: string | null;
    reason: SelfieReason;
    selfie_at: string;
  }[];
  /** Asked for and not sent yet. */
  not_sent: number;
};

/** `admin_selfie_check`. */
export type SelfieCheck = {
  check_id: string;
  user_id: string;
  first_name: string | null;
  phone_e164: string | null;
  reason: SelfieReason;
  asked_at: string;
  selfie_at: string;
  note: string | null;
  asked_by: string | null;
  refusals: number;
  photos: { id: string; path: string; position: number; moderation: string; new: boolean }[];
};

/** A banned account's kept face, as `admin_face_check` gives it. */
export type BannedFace = {
  id: string;
  banned_at: string;
  gender: string | null;
  birth_year: number | null;
  city_code: string | null;
  has_picture: boolean;
  /** Set when the photo provider matched it, 0 to 100. */
  similarity: number | null;
  /** Null once the banned account is erased. */
  member_id: string | null;
  first_name: string | null;
};

export type FaceCheck = {
  matches: BannedFace[];
  look_alikes: BannedFace[];
  /** How many banned faces are kept in all. */
  kept: number;
};

/** `admin_member_standing`. */
export type MemberStanding = {
  cancellations: { at: string; late: boolean; paused_until: string | null }[];
  selfie_check: {
    id: string;
    reason: SelfieReason;
    asked_at: string;
    due_by: string;
    selfie_at: string | null;
    note: string | null;
    held: boolean;
  } | null;
  last_checked_at: string | null;
  face_kept: boolean;
};

export type ReviewStats = { days: number; decided: number; median_seconds: number | null };

const reasons: Record<SelfieReason, string> = {
  yearly: "A year since the last check",
  photos: "Most of the photos are new",
  did_not_match: "Someone who met them said the photos didn't match",
  staff: "Staff asked",
};

export function selfieReasonWords(reason: string): string {
  return Object.hasOwn(reasons, reason) ? reasons[reason as SelfieReason] : reason;
}

/** "Man, born 1996" from what is kept of a banned face. */
export function faceWords(face: Pick<BannedFace, "first_name" | "gender" | "birth_year">): string {
  const gender = face.gender ? face.gender[0]!.toUpperCase() + face.gender.slice(1) : null;
  return (
    [face.first_name, gender, face.birth_year ? `born ${face.birth_year}` : null]
      .filter(Boolean)
      .join(", ") || "A banned account"
  );
}

/** "3 h", "2 days": half of the profiles waited less than this. */
export function waitWords(seconds: number): string {
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return `${minutes} min`;
  if (minutes < 48 * 60) return `${Math.round(minutes / 60)} h`;
  return `${Math.round(minutes / 1440)} days`;
}

export function reviewStatsWords(stats: ReviewStats): string {
  if (stats.decided === 0 || stats.median_seconds === null) {
    return `No profile was decided in the last ${stats.days} days.`;
  }
  return (
    `Median review time: ${waitWords(stats.median_seconds)} from sending in to a decision ` +
    `(${stats.decided} ${stats.decided === 1 ? "profile" : "profiles"}, last ${stats.days} days).`
  );
}

const messages: ErrorTable = {
  not_pending: "This selfie isn't waiting any more. Someone else may have decided it.",
  not_allowed: "Your role can't do this, or it is your own check.",
  reason_required: "Say why. The member reads it: 5 to 200 characters.",
  not_verified: "Only an approved member can be asked for a new selfie.",
};

export function selfieError(code: unknown): string | null {
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  accepted: "Accepted. They are told there is nothing else to do.",
  refused: "Refused. They are told why and asked for another.",
};

export function selfieNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
