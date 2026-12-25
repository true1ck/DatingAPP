/** Date feedback for staff (`admin_date_feedback`, supabase/migrations/0291_date_feedback_desk.sql). */

export type FeedbackView = "matching" | "concerns";

export type FeedbackRow = {
  date_id: string;
  created_at: string;
  city_code: string;
  date_at: string | null;
  member_id: string;
  member: string;
  other_id: string;
  other: string;
  meet_again: "yes" | "not_sure" | "no" | null;
  matched_profile: "yes" | "mostly" | "no" | null;
  felt_safe: boolean | null;
  showed_up: boolean;
  comment: string | null;
  /** The pair's score parts from the writer's side, when a run scored them. */
  parts: Record<string, number> | null;
};

export type FeedbackPage = {
  totals: {
    since: string;
    answers: number;
    meet_again_yes: number;
    meet_again_not_sure: number;
    meet_again_no: number;
    felt_unsafe: number;
    not_as_profile: number;
    research: number;
  };
  rows: FeedbackRow[];
  more: boolean;
};

export function viewParam(value: unknown): FeedbackView {
  return value === "concerns" ? "concerns" : "matching";
}

/** A timestamp as the next page's starting point, or nothing. */
export function beforeParam(value: unknown): string | null {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}T[\d:.]+(Z|[+-]\d{2}:\d{2})$/.test(value) &&
    !Number.isNaN(Date.parse(value))
    ? value
    : null;
}

const meetAgain = { yes: "Would meet again", not_sure: "Not sure about meeting again", no: "Would not meet again" };
const asProfile = { yes: "Looked like their profile", mostly: "Mostly like their profile", no: "Not as their profile" };

/** What was answered, in words; concerns are marked so that they stand out. */
export function answerWords(row: FeedbackRow): { text: string; concern: boolean }[] {
  const out: { text: string; concern: boolean }[] = [];
  if (!row.showed_up) out.push({ text: `${row.other} did not turn up`, concern: true });
  if (row.meet_again) out.push({ text: meetAgain[row.meet_again], concern: false });
  if (row.matched_profile) {
    out.push({ text: asProfile[row.matched_profile], concern: row.matched_profile === "no" });
  }
  if (row.felt_safe !== null) {
    out.push({ text: row.felt_safe ? "Felt safe" : "Did not feel safe", concern: !row.felt_safe });
  }
  return out;
}
