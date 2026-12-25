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
  /** Still waiting for a reviewer. */
  waiting: number;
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

/**
 * Two identical notes matter only when they are about one of the two. The plain
 * template speaks to both ("You both ...", services/engine/mila_engine/notes.py)
 * and can be approved as it is.
 */
export function sameNotes(pair: Pick<ReviewPair, "note_for_a" | "note_for_b">): boolean {
  const { note_for_a: a, note_for_b: b } = pair;
  return !!a && a === b && !/^(You both |You have enough in common )/.test(a);
}

/** Why a run proposed nobody, from its own counts. */
export function noPairsWords(run: Pick<MatchRun["run"], "pool_size" | "pairs_considered">): string {
  const pool = run.pool_size ?? 0;
  if (pool === 0) {
    return "Nobody was ready to be matched: members join in once their profile is approved.";
  }
  if (pool === 1) return "Only 1 member was ready to be matched, and it takes two.";
  if (run.pairs_considered === 0) {
    return `None of the ${pool} members in the pool can be introduced to each other: for every two of them, one is not who the other wants to meet, fails a must-have such as age or distance, or they have been introduced before. Introduce by hand shows what each wants.`;
  }
  return `${run.pairs_considered ?? "Some"} possible pairs pass the must-haves, but none scored high enough, or those members already have their introductions for this week.`;
}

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
  not_agreed:
    "No new notes: one of them has not agreed to the current privacy notice yet, so nothing of theirs goes to the note writer. Try again once they have.",
  mixed_world: "Test members and real members can't be introduced to each other.",
  too_short: "Type at least 2 letters of the name.",
  already_run:
    "This week's matching has already run; it is the one shown. To pair people approved since, press Extra run.",
  busy: "A run for this city is already going. Reload in a minute.",
};

export function matchError(code: unknown): string | null {
  return errorText(errors, code);
}

/** Why a request for new notes wrote none, when the engine says. */
export function notWritten(answer: unknown): string | null {
  const { rewritten, not_agreed: waiting } = (answer ?? {}) as {
    rewritten?: unknown;
    not_agreed?: unknown;
  };
  return rewritten === 0 && typeof waiting === "number" && waiting > 0 ? "not_agreed" : null;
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
  if (code === "saved") return "Notes saved.";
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
 * (supabase/migrations/0145_drop_follows_settings.sql), so the warning names both times.
 */
export function holdTime(dropTime: string): string {
  const [hour = 20, minute = 0] = dropTime.split(":").map(Number);
  const total = (hour * 60 + minute - 30 + 1440) % 1440;
  return `${String(Math.floor(total / 60)).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`;
}

/** Whether the moment unreviewed pairs are held has gone by for that drop day. */
export function holdPassed(dropDay: string, dropTime: string, now: Date): boolean {
  const drop = Date.parse(`${dropDay}T${dropTime.slice(0, 5)}:00+05:30`);
  return now.getTime() >= drop - 30 * 60_000;
}

/** A run can be sent until two days after its drop day (`admin_send_drop`). */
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

/** The engine answers a run it didn't make with why. */
export function notStarted(answer: unknown): "already_run" | "busy" | null {
  const reply = (answer ?? {}) as { already_run?: unknown; busy?: unknown };
  return reply.already_run === true ? "already_run" : reply.busy === true ? "busy" : null;
}

/** A run whose pairs still want a reviewer and can still be sent. */
export function awaitingReview(runs: RunSummary[], now: Date = new Date()): RunSummary[] {
  return runs.filter((r) => r.waiting > 0 && (!r.week_start || canStillSend(r.week_start, now)));
}

/**
 * Which run Match review opens: the one asked for; the newest just after
 * starting one; otherwise the newest with pairs still to review, a real run
 * before a test one, so that a later empty run doesn't hide them.
 */
export function runToShow(
  runs: RunSummary[],
  tests: ReadonlySet<string>,
  asked: string | undefined,
  justStarted: boolean,
  now: Date = new Date(),
): string | undefined {
  const found = runs.find((r) => r.id === asked);
  if (found) return found.id;
  if (!justStarted) {
    const open = awaitingReview(runs, now);
    const pick = open.find((r) => !tests.has(r.id)) ?? open[0];
    if (pick) return pick.id;
  }
  return runs[0]?.id;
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

/**
 * Only a first name is looked up from these pages: what is typed goes in the
 * page's address, which servers log, so a phone number mustn't.
 */
export function nameQuery(value: unknown): string | null {
  const name = typeof value === "string" ? value.trim() : "";
  return name.length >= 2 && name.length <= 40 && !/\d/.test(name) ? name : null;
}

/** A line of `admin_unmatched`: no introduction in the last seven days. */
export type Unmatched = {
  id: string;
  first_name: string;
  gender: string;
  age: number;
  area: string | null;
  last_intro_at: string | null;
  joined_at: string;
};

/** What `admin_match_wants` says about someone being introduced by hand. */
export type Wants = {
  interested_in: string[];
  age_min: number | null;
  age_max: number | null;
  /** The age range is one they won't go outside. */
  age_must: boolean;
  /** Why they can't be introduced to the person already chosen. */
  problem: string | null;
};

const meet: Readonly<Record<string, string>> = {
  woman: "women",
  man: "men",
  nonbinary: "non-binary people",
};

/** "wants men, 25 to 32". */
export function wantsWords(wants: Wants | undefined): string {
  if (!wants) return "";
  const who = wants.interested_in.map((g) => (Object.hasOwn(meet, g) ? meet[g]! : g));
  const people = who.length > 0 ? who.join(" and ") : "nobody yet";
  const { age_min: min, age_max: max } = wants;
  const ages =
    min !== null && max !== null
      ? `, ${min} to ${max}${wants.age_must ? " only" : ""}`
      : "";
  return `wants ${people}${ages}`;
}
