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
    params: unknown;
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
  invalid_pair: "These two can't be introduced.",
  mixed_world: "Test members and real members can't be introduced to each other.",
  too_short: "Type at least 2 letters of the name.",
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
  if (code === "introduced") return "Sent. Both are being told now.";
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

/** The engine marks a run over test members only in what it was run with. */
export function isTestRun(params: unknown): boolean {
  return typeof params === "object" && params !== null && "test" in params && params.test === true;
}

/** What to ask `engine-trigger` for. A test run is a manual run over test members. */
export function runRequest(kind: string, city_code: string): Record<string, unknown> {
  return kind === "test" ? { kind: "manual", city_code, test: true } : { kind, city_code };
}

export type Person = {
  member: MiniProfile;
  /** One of their pairs in the run, which the list of scores is asked through. */
  intro_id: string;
  /** Who the run has already paired them with. */
  paired: string[];
};

/** Everyone in a run's pairs, by first name. */
export function peopleIn(pairs: ReviewPair[]): Person[] {
  const people = new Map<string, Person>();
  for (const pair of pairs) {
    for (const [member, other] of [
      [pair.a, pair.b],
      [pair.b, pair.a],
    ] as const) {
      const person = people.get(member.id);
      if (person) person.paired.push(other.id);
      else people.set(member.id, { member, intro_id: pair.intro_id, paired: [other.id] });
    }
  }
  return [...people.values()].sort((a, b) => a.member.first_name.localeCompare(b.member.first_name));
}

export type Partner = {
  member: MiniProfile;
  /** Null when the run didn't score these two together. */
  score: number | null;
  at_cap: boolean;
};

/**
 * Who could be introduced to this person by hand: those the run scored with
 * them, best first, then everyone else in it. Pairs the run already made are
 * left out; they are approved on the review page.
 */
export function partnersFor(
  person: Person,
  scored: SwapCandidate[],
  people: Person[],
): Partner[] {
  const taken = new Set([person.member.id, ...person.paired]);
  const partners: Partner[] = scored
    .filter((c) => !taken.has(c.member.id))
    .map((c) => ({ member: c.member, score: c.final, at_cap: c.at_cap }));
  for (const found of partners) taken.add(found.member.id);
  for (const other of people) {
    if (!taken.has(other.member.id)) {
      partners.push({ member: other.member, score: null, at_cap: false });
    }
  }
  return partners;
}

/** A line of `admin_member_search`. */
export type FoundMember = {
  id: string;
  first_name: string;
  age: number;
  city_code: string | null;
  state: string;
  suspended: boolean;
  is_test: boolean;
};

/** What a hand introduction shows of `admin_member`'s answer. */
export type MemberProfile = {
  id: string;
  first_name: string;
  age: number;
  gender: string;
  city_code: string | null;
  area: string | null;
  job_title: string | null;
  intent: string | null;
  photos: { path: string; moderation: string }[];
  prompts: { question: string; answer: string }[];
};

/**
 * Only a first name is looked up from these pages: what is typed goes in the
 * page's address, which servers log, so a phone number mustn't.
 */
export function nameQuery(value: unknown): string | null {
  const name = typeof value === "string" ? value.trim() : "";
  return name.length >= 2 && name.length <= 40 && !/\d/.test(name) ? name : null;
}

/** Those found who could be introduced in this city: approved and not suspended. */
export function introducible(found: FoundMember[], cityCode: string, except?: string): FoundMember[] {
  return found.filter(
    (m) =>
      m.id !== except &&
      m.city_code === cityCode &&
      !m.suspended &&
      (m.state === "approved" || m.state === "active"),
  );
}

export function miniProfile(member: MemberProfile): MiniProfile {
  const { id, first_name, age, gender, area, job_title, intent, prompts } = member;
  const photo_path = member.photos.find((p) => p.moderation === "approved")?.path ?? null;
  return { id, first_name, age, gender, area, job_title, intent, photo_path, prompts };
}
