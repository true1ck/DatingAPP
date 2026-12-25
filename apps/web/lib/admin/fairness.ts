/** The monthly fairness check (`admin_fairness`, supabase/migrations/0290_fairness_and_empty_runs.sql). */

export type By = "gender" | "age" | "area";

export type FairGroup = {
  by: By;
  group: string;
  eligible: number;
  missed: number;
  share: number;
  over: boolean;
};

export type FairNow = {
  eligible: number;
  missed: number;
  share: number | null;
  groups: FairGroup[];
};

export type FairCheck = {
  month: string;
  checked_at: string;
  eligible: number;
  missed: number;
  share: number | null;
  over: FairGroup[];
};

export type FairCity = {
  city_code: string;
  name: string;
  weekly_matching_open: boolean;
  weekly_matching_since: string | null;
  now: FairNow | null;
  checks: FairCheck[];
};

export const groupings: { by: By; title: string; column: string }[] = [
  { by: "gender", title: "By gender", column: "Gender" },
  { by: "age", title: "By age", column: "Age" },
  { by: "area", title: "By area", column: "Area" },
];

const genders: Record<string, string> = {
  woman: "Women",
  man: "Men",
  nonbinary: "Non-binary",
  unknown: "Not given",
};

export function groupName(by: By, group: string): string {
  if (by === "gender") return Object.hasOwn(genders, group) ? genders[group]! : group;
  if (by === "age") return group === "unknown" ? "Not known" : group;
  return group;
}

/** "23%"; nothing to divide is said in words. */
export function percent(share: number | null): string {
  return share === null ? "None yet" : `${Math.round(share * 100)}%`;
}

/** The groups of one kind, worst first. */
export function groupsBy(now: FairNow, by: By): FairGroup[] {
  return now.groups
    .filter((g) => g.by === by)
    .sort((a, b) => b.share - a.share || a.group.localeCompare(b.group));
}

export function overWords(over: FairGroup[]): string {
  return over.length === 0
    ? "No group over the line"
    : over.map((g) => `${groupName(g.by, g.group)} ${percent(g.share)}`).join(", ");
}

/** Whether weekly introductions are too young to judge 4 weeks of them. */
export function tooYoung(since: string | null, now: Date = new Date()): boolean {
  return since !== null && now.getTime() - Date.parse(since) < 28 * 86_400_000;
}
