/** Shapes returned by the match review RPCs (supabase/migrations/0015_matching_ops.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";

export type MiniProfile = {
  id: string;
  first_name: string;
  gender: string;
  age: number;
  area: string | null;
  job_title: string | null;
  intent: string | null;
  photo_path: string | null;
  prompts: { question: string; answer: string }[];
};

export type Parts = { ab?: Record<string, number>; ba?: Record<string, number> };

export type ReviewPair = {
  intro_id: string;
  status: string;
  final: number | null;
  is_explore: boolean;
  note_for_a: string | null;
  note_for_b: string | null;
  score_ab: number | null;
  score_ba: number | null;
  parts: Parts | null;
  a: MiniProfile;
  b: MiniProfile;
};

/** A line of `admin_runs`. */
export type RunSummary = {
  id: string;
  city_code: string;
  kind: string;
  week_start: string | null;
  status: string;
  pool_size: number | null;
  pairs_proposed: number | null;
  approved: number;
  held: number;
  error: string | null;
  started_at: string;
};

export type MatchRun = {
  run: {
    id: string;
    city_code: string;
    kind: string;
    week_start: string | null;
    status: string;
    pool_size: number | null;
    pairs_considered: number | null;
    pairs_proposed: number | null;
  };
  pairs: ReviewPair[];
};

export type SwapCandidate = {
  member: MiniProfile;
  final: number;
  at_cap: boolean;
};

export const PAGE_SIZE = 25;
export const BULK_APPROVE_SCORE = 0.75;

const errors: ErrorTable = {
  not_found: "That run or introduction no longer exists.",
  already_sent: "That introduction has already been sent or closed.",
  note_required: "Both notes are needed.",
  too_long: "That note is too long.",
  contains_contact_details: "Notes can't carry contact details or links.",
  invalid_swap: "That member can't be introduced to them.",
  at_cap: "That member already has this week's limit.",
  stale_run: "That run is too old to send. Start a new one.",
  engine_not_configured: "The matching engine isn't set up here.",
  engine_unavailable: "The matching engine didn't answer. Try again.",
};

export function matchError(code: unknown): string | null {
  return errorText(errors, code);
}

export function matchNotice(
  code: string | string[] | undefined,
  count: string | string[] | undefined,
): string | null {
  const n = typeof count === "string" && /^\d{1,6}$/.test(count) ? Number(count) : 0;
  if (code === "approved") return `Approved ${n}.`;
  if (code === "sent") return `Sent to ${n} members.`;
  if (code === "started") return "Matching has started. Reload in a minute to see the run.";
  if (code === "rewritten") return "New notes written. Check them, then approve again.";
  return null;
}

export function pageOf<T>(items: T[], page: number): { items: T[]; page: number; pages: number } {
  const pages = Math.max(1, Math.ceil(items.length / PAGE_SIZE));
  const current = Number.isInteger(page) ? Math.min(Math.max(page, 1), pages) : 1;
  const start = (current - 1) * PAGE_SIZE;
  return { items: items.slice(start, start + PAGE_SIZE), page: current, pages };
}

/** The middle score of a run's pairs, or null when there are none. */
export function medianScore(pairs: { final: number | null }[]): number | null {
  const scores = pairs.map((p) => p.final).filter((s) => s !== null).sort((a, b) => a - b);
  if (scores.length === 0) return null;
  const middle = Math.floor(scores.length / 2);
  return scores.length % 2 ? scores[middle]! : (scores[middle - 1]! + scores[middle]!) / 2;
}

/**
 * Unreviewed pairs are held half an hour before the drop
 * (supabase/migrations/0016_foundations.sql), so the warning names both times.
 */
export function holdTime(dropTime: string): string {
  const [hour = 20, minute = 0] = dropTime.split(":").map(Number);
  const total = (hour * 60 + minute - 30 + 1440) % 1440;
  return `${String(Math.floor(total / 60)).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`;
}

/** A run can be sent until two days after its Thursday (`admin_send_drop`). */
export function canStillSend(weekStart: string, now: Date): boolean {
  const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" }).format(now);
  return Date.parse(today) - Date.parse(weekStart) <= 2 * 86_400_000;
}

export function formatParts(parts: Record<string, number> | undefined): string {
  return Object.entries(parts ?? {})
    .map(([name, value]) => `${words(name)} ${value.toFixed(2)}`)
    .join(" · ");
}
