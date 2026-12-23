/** Shapes returned by the review RPCs (supabase/migrations/0014_onboarding.sql). */
export type ReviewProfile = {
  user_id: string;
  first_name: string;
  age: number;
  gender: string;
  city_code: string;
  area: string | null;
  job_title: string | null;
  company: string | null;
  education: string | null;
  legal_initial: string | null;
  verification: {
    status: string;
    liveness_passed: boolean | null;
    name_match: boolean | null;
    face_match_score: number | null;
  } | null;
  photos: { id: string; path: string; position: number; moderation: string }[];
  prompts: { id: string; question: string; answer: string; moderation: string }[];
  flags: string[];
};

export type ModerationItem = {
  queue_id: string;
  item_type: string;
  user_id: string;
  reason: string;
  first_name: string;
  job_title: string | null;
  company: string | null;
  education: string | null;
  photo_path: string | null;
  prompt_answer: string | null;
};

const messages: Record<string, string> = {
  need_3_photos: "Fewer than 3 photos are approved. Ask for changes instead.",
  need_3_prompts: "Fewer than 3 prompts are approved. Ask for changes instead.",
  reason_required: "Say what needs to change, in 5 to 500 characters.",
  not_pending: "Someone else has already decided this.",
  not_allowed: "Your role can't do this.",
};

/** Only known codes are shown, so a crafted link can't put words on the page. */
export function reviewError(code: string | string[] | undefined): string | null {
  if (typeof code !== "string") return null;
  return messages[code] ?? "That didn't work. Try again.";
}
