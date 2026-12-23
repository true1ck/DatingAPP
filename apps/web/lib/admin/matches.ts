/** Shapes returned by the match review RPCs (supabase/migrations/0015_matching_ops.sql). */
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

const errors: Record<string, string> = {
  not_found: "That run or introduction no longer exists.",
  already_sent: "That introduction has already been sent or closed.",
  note_required: "Both notes are needed.",
  too_long: "That note is too long.",
  contains_contact_details: "Notes can't carry contact details or links.",
  invalid_swap: "That member can't be introduced to them.",
  at_cap: "That member already has this week's limit.",
  stale_run: "That run is too old to send. Start a new one.",
  not_allowed: "Your role can't do this.",
  engine_not_configured: "The matching engine isn't set up here.",
  engine_unavailable: "The matching engine didn't answer. Try again.",
};

/** Only known codes are shown, so a crafted link can't put words on the page. */
export function matchError(code: string | string[] | undefined): string | null {
  if (typeof code !== "string") return null;
  return errors[code] ?? "That didn't work. Try again.";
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

export function formatParts(parts: Record<string, number> | undefined): string {
  return Object.entries(parts ?? {})
    .map(([name, value]) => `${name.replaceAll("_", " ")} ${value.toFixed(2)}`)
    .join(" · ");
}
