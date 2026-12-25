/** Two whole profiles (`admin_pair_profiles`, supabase/migrations/0292_pair_profiles.sql). */
import { words } from "../format.ts";
import type { Parts } from "./matches.ts";
import { intentWords } from "./review.ts";

export type FullProfile = {
  id: string;
  first_name: string;
  gender: string;
  interested_in: string[];
  age: number;
  area_id: string | null;
  area: string | null;
  intent: string | null;
  job_title: string | null;
  company: string | null;
  education: string | null;
  height_cm: number | null;
  languages: string[];
  religion: string | null;
  diet: string | null;
  smoking: string | null;
  drinking: string | null;
  has_children: boolean | null;
  wants_children: string | null;
  photos: string[];
  prompts: { question: string; answer: string }[];
  interview: { question: string; answer: string }[];
  preferences: { attribute: string; importance: "must" | "nice"; value: Record<string, unknown> }[];
};

export type PairProfiles = {
  intro_id: string;
  run_id: string | null;
  city_code: string;
  status: string;
  final: number | null;
  note_for_a: string | null;
  note_for_b: string | null;
  score_ab: number | null;
  score_ba: number | null;
  parts: Parts | null;
  travel_minutes: number | null;
  a: FullProfile;
  b: FullProfile;
};

const list = (value: unknown) =>
  Array.isArray(value) ? value.map((v) => words(String(v))).join(", ") : "";

const said = (value: string | null) => (value ? words(value) : "Not said");

/** The rows of the comparison table: one label, what each of them says. */
export function basics(a: FullProfile, b: FullProfile): { label: string; a: string; b: string }[] {
  const row = (label: string, of: (p: FullProfile) => string) => ({ label, a: of(a), b: of(b) });
  return [
    row("Age", (p) => String(p.age)),
    row("Gender", (p) => words(p.gender)),
    row("Looking for", (p) => list(p.interested_in) || "Not said"),
    row("Area", (p) => p.area ?? "Not said"),
    row("Wants", (p) => (p.intent ? intentWords(p.intent) : "Not said")),
    row("Work", (p) => [p.job_title, p.company].filter(Boolean).join(", ") || "Not said"),
    row("Education", (p) => p.education ?? "Not said"),
    row("Height", (p) => (p.height_cm ? `${p.height_cm} cm` : "Not said")),
    row("Languages", (p) => p.languages.join(", ") || "Not said"),
    row("Religion", (p) => p.religion ?? "Not said"),
    row("Diet", (p) => said(p.diet)),
    row("Smoking", (p) => said(p.smoking)),
    row("Drinking", (p) => said(p.drinking)),
    row("Has children", (p) => (p.has_children === null ? "Not said" : p.has_children ? "Yes" : "No")),
    row("Wants children", (p) => said(p.wants_children)),
  ];
}

/** Interview questions either of them answered, lined up. */
export function interviewRows(a: FullProfile, b: FullProfile): { label: string; a: string; b: string }[] {
  const questions = [...new Set([...a.interview, ...b.interview].map((x) => x.question))];
  const answer = (p: FullProfile, question: string) =>
    p.interview.find((x) => x.question === question)?.answer ?? "Not answered";
  return questions.map((q) => ({ label: q, a: answer(a, q), b: answer(b, q) }));
}

const attributes: Record<string, string> = {
  age: "Age",
  travel_minutes: "Travel time",
  intent: "Intent",
  religion: "Religion",
  diet: "Diet",
  smoking: "Smoking",
  drinking: "Drinking",
  children: "Children",
  languages: "Languages",
  height: "Height",
};

/** What one of them asks of the other, as a sentence. */
export function preferenceWords(pref: FullProfile["preferences"][number]): string {
  const name = attributes[pref.attribute] ?? words(pref.attribute);
  const value = pref.value;
  let wants: string;
  if (pref.attribute === "age") wants = `${String(value.min)} to ${String(value.max)}`;
  else if (pref.attribute === "height") wants = `${String(value.min)} to ${String(value.max)} cm`;
  else if (pref.attribute === "travel_minutes") wants = `up to ${String(value.max)} minutes`;
  else if (pref.attribute === "intent") {
    wants = Array.isArray(value.any_of) ? value.any_of.map((v) => intentWords(String(v))).join(", ") : "";
  } else {
    const parts = [list(value.any_of)];
    if (typeof value.has_children === "boolean") {
      parts.push(value.has_children ? "has children" : "has no children");
    }
    wants = parts.filter(Boolean).join("; ");
  }
  return `${name}: ${wants}`;
}

export const mustsOf = (p: FullProfile) =>
  p.preferences.filter((x) => x.importance === "must").map(preferenceWords);
export const nicesOf = (p: FullProfile) =>
  p.preferences.filter((x) => x.importance === "nice").map(preferenceWords);
