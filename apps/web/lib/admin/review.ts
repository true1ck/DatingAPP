/** Shapes returned by the review RPCs (supabase/migrations/0034_review_and_identity.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";

/** Who has said they are on something (`admin_claim`). A claim lapses after half an hour. */
export type Claim = { by: string | null; mine: boolean; at: string } | null;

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
  intent: string | null;
  height_cm: number | null;
  languages: string[];
  submitted_at: string;
  legal_initial: string | null;
  verification: {
    status: string;
    liveness_passed: boolean | null;
    name_match: boolean | null;
    face_match_score: number | null;
    /** A person made the check on a video call, and who. */
    checked_by_call: boolean;
    checked_by: string | null;
    /** The selfie is still kept (30 days). */
    selfie: boolean;
  } | null;
  /** What they wrote in the interview. */
  interview: { question: string; answer: string }[];
  photos: {
    id: string;
    path: string;
    position: number;
    moderation: string;
    has_face: boolean | null;
    matches_selfie: boolean | null;
  }[];
  prompts: { id: string; question: string; answer: string; moderation: string }[];
  flags: string[];
  /** The safety team has an open report about this profile. */
  with_safety: boolean;
  /** What of the text has changed and waits; sent back with an approval. */
  edits: string | null;
  claim: Claim;
};

/** What `admin_moderation_extras` adds about a queued item. */
export type ModerationExtra = {
  /** The question a prompt answer is to. */
  question: string | null;
  /** What an edited answer said when it was last approved. */
  previous: { question: string; answer: string } | null;
  /** Whether the safety team has been asked, and if their report is still open. */
  safety: "open" | "closed" | null;
};

export type ModerationItem = {
  queue_id: string;
  item_type: string;
  user_id: string;
  reason: string;
  created_at: string;
  first_name: string;
  age: number | null;
  city_code: string | null;
  /** Their first photo, to tell two people of one name apart. */
  main_photo_path: string | null;
  /** Chat messages only: who it was written to. */
  other_first_name: string | null;
  /** Messages of theirs a reviewer refused in the last 30 days. */
  refused_30d: number;
  job_title: string | null;
  company: string | null;
  education: string | null;
  photo_path: string | null;
  /** The member's photos, for items about the profile as a whole. */
  photos: { photo_id: string; storage_path: string; position: number; moderation: string }[] | null;
  prompt_answer: string | null;
  note_text: string | null;
  /** Chat messages only: what was written, and up to five messages before it. */
  message_text: string | null;
  message_context: ContextMessage[] | null;
};

export type ContextMessage = {
  /** `sender` wrote the message being judged. */
  from: "sender" | "other";
  body: string;
  created_at: string;
  held: boolean;
};

/** The queues return at most this many; more are waiting when they're full. */
export const PROFILE_QUEUE_LIMIT = 50;
export const EDIT_QUEUE_LIMIT = 100;

const messages: ErrorTable = {
  not_allowed: "Your role can't do this.",
  need_3_photos: "Fewer than 3 photos are approved. Ask for changes instead.",
  need_3_prompts: "Fewer than 3 prompts are approved. Ask for changes instead.",
  reason_required: "Say what needs to change, in 5 to 500 characters.",
  not_pending: "Someone else has already decided this.",
  changed: "They changed their profile while you were reading it. Read it again, then decide.",
  with_safety: "The safety team is looking at this person. Approve after they have finished.",
  already_sent: "The safety team already has this one.",
  invalid_category: "Choose what worries you.",
};

export function reviewError(code: unknown): string | null {
  return errorText(messages, code);
}

export function editError(code: unknown): string | null {
  return errorText(
    {
      ...messages,
      // A change by the member puts the item back in the queue as a new one.
      not_pending: "Already decided, or the member has just changed it. Reload to see it.",
      reason_required: "Give a reason for rejecting it.",
    },
    code,
  );
}

/**
 * The words a queued item is about, or null when this page has none to show.
 * Nothing may be approved that the reviewer can't see, so kinds added to the
 * queue later stay unapprovable until they are listed here.
 */
export function itemText(item: ModerationItem): string | null {
  const written =
    item.item_type === "note"
      ? item.note_text
      : item.item_type === "message"
        ? item.message_text
        : item.item_type === "prompt"
          ? item.prompt_answer
          : item.item_type === "profile"
            ? [item.job_title, item.company, item.education].filter(Boolean).join(" · ")
            : null;
  return written?.trim() ? written : null;
}

/** Flags about the member themselves: there are no words or picture to show, only a decision. */
const ABOUT_THE_MEMBER = new Set(["did_not_match_photos", "similar_to_banned"]);

export function aboutTheMember(item: ModerationItem): boolean {
  return item.item_type === "profile" && ABOUT_THE_MEMBER.has(item.reason);
}

/** What each decision does, where it isn't obvious. */
export function decisionEffect(item: ModerationItem): string | null {
  if (item.item_type === "note") {
    return "If you reject it, the note is never shown. Their yes still counts.";
  }
  if (item.item_type === "profile") {
    return "Approve clears the flag. Reject sends an approved profile back to them with your reason, and takes them out of matching until a reviewer approves it again.";
  }
  if (item.item_type !== "message") return null;
  return item.reason === "chat_hold"
    ? "Not delivered yet. Approve delivers it; reject means it is never seen. The sender isn't told either way, and a third refusal in 30 days goes to the safety team."
    : "Already delivered. Approve leaves it in the chat; reject takes it out. A third refusal in 30 days goes to the safety team.";
}

/** How close a sender is to the safety team, said beside their message. */
export function strikeWords(item: Pick<ModerationItem, "item_type" | "refused_30d">): string | null {
  if (item.item_type !== "message") return null;
  const n = item.refused_30d;
  if (n === 0) return "None of their messages has been refused in the last 30 days.";
  const said = `${n} of their messages ${n === 1 ? "has" : "have"} been refused in the last 30 days.`;
  return n >= 2 ? `${said} Rejecting this one sends them to the safety team.` : said;
}

/** Why something is in front of a reviewer, in words. */
export function flagWords(reason: string): string {
  return Object.hasOwn(FLAGS, reason) ? FLAGS[reason]! : words(reason);
}

const FLAGS: Readonly<Record<string, string>> = {
  edited: "Changed after approval",
  profile_text_edited: "Profile text changed",
  photo_check: "A photo needs a person to look",
  name_mismatch: "Name doesn't match the ID",
  gender_mismatch: "Gender doesn't match the ID",
  verification_manual_review: "Identity check needs a person",
  edited_during_review: "Changed while waiting for review",
  note_check: "Note needs a person to look",
  chat_hold: "Asks for money and says where to send it",
  ai_screen: "Flagged by the automatic second check",
  did_not_match_photos: "Two people who met them say they don't match their photos",
  similar_to_banned: "Same first name and birthday as a banned member",
};

const TYPES: Readonly<Record<string, string>> = {
  photo: "Photo",
  prompt: "Prompt answer",
  profile: "Profile text",
  note: "Note sent with a yes",
  message: "Chat message",
};

export function itemWords(type: string): string {
  return Object.hasOwn(TYPES, type) ? TYPES[type]! : words(type);
}

/** Starting points for what to tell a member; the reviewer can edit them. */
export const READY_REASONS = [
  {
    key: "face",
    label: "Face not clear",
    text: "Please use photos where your face is clear and unfiltered.",
  },
  {
    key: "group",
    label: "First photo not alone",
    text: "Make your first photo one of you alone, so people know who you are.",
  },
  {
    key: "selfie",
    label: "Unlike the selfie",
    text: "At least one photo doesn't look like your selfie. Please use recent photos of yourself.",
  },
  {
    key: "contact",
    label: "Contact details",
    text: "Please remove phone numbers, handles and links from your photos and answers.",
  },
  {
    key: "short",
    label: "Answers too thin",
    text: "Say a little more in your prompt answers, so people have something to start from.",
  },
  {
    key: "rules",
    label: "Against the rules",
    text: "A photo or answer breaks our community rules. Please replace it.",
  },
] as const;

export type Check = { label: string; result: string; concern: boolean };

const yesNo = (label: string, value: boolean | null, yes: string, no: string): Check => ({
  label,
  result: value === null ? "Not checked" : value ? yes : no,
  concern: value !== true,
});

const intents: Readonly<Record<string, string>> = {
  serious: "Something serious",
  marriage_1_2y: "Marriage in a year or two",
  marriage_open: "Open to marriage",
  not_sure: "Not sure yet",
};

export function intentWords(intent: string | null): string {
  if (!intent) return "Not said";
  return Object.hasOwn(intents, intent) ? intents[intent]! : words(intent);
}

const capitalised = (value: string) => value.charAt(0).toUpperCase() + value.slice(1);

/** Where a reviewer's concern can be sent (`admin_review_flag`). */
export const flagCategories = [
  { value: "fake", label: "Looks fake, or someone else's photos" },
  { value: "underage", label: "May be under age" },
  { value: "scam", label: "Scam or asking for money" },
  { value: "harassment", label: "Harassment or abuse" },
  { value: "inappropriate", label: "Inappropriate content" },
  { value: "safety", label: "A risk to other people" },
  { value: "other", label: "Something else" },
] as const;

export type Decided = {
  first_name: string | null;
  decision: string;
  by: string | null;
  mine: boolean;
  at: string;
} | null;

const done: Readonly<Record<string, (whose: string) => string>> = {
  approve: (whose) => `approved ${whose}`,
  request_changes: (whose) => `sent ${whose} back for changes`,
  reject: (whose) => `rejected ${whose} for good`,
};

/** What became of a profile, naming whose it was. Null when nothing is recorded. */
export function decidedWords(decided: Decided): string | null {
  if (!decided || !Object.hasOwn(done, decided.decision)) return null;
  const whose = `${decided.first_name || "that member"}'s profile`;
  const who = decided.mine ? "You" : (decided.by ?? "A colleague");
  return `${who} ${done[decided.decision]!(whose)}.`;
}

/** The identity check, in words. */
export function identityChecks(verification: ReviewProfile["verification"]): Check[] {
  if (!verification) return [{ label: "Identity check", result: "Not done", concern: true }];
  const score = verification.face_match_score;
  // On a call a person compares the face and reads the name: nothing is scored.
  const called = verification.checked_by_call && verification.status === "passed";
  const by = verification.checked_by ?? "staff";
  const name = yesNo("Name against ID", verification.name_match, "Matches", "Doesn't match");
  return [
    {
      label: "Identity check",
      result: capitalised(words(verification.status)),
      concern: verification.status !== "passed",
    },
    yesNo("Live person", verification.liveness_passed, "Passed", "Failed"),
    called && verification.name_match === null
      ? { label: name.label, result: "No name was written down on the call", concern: false }
      : name,
    called && score === null
      ? { label: "Selfie against ID", result: `Checked on the call by ${by}`, concern: false }
      : {
          label: "Selfie against ID",
          result: score === null ? "Not checked" : `${Math.round(score * 100)}% alike`,
          concern: score === null,
        },
  ];
}

/** What the automatic check saw in one photo. */
export function photoWords(photo: ReviewProfile["photos"][number]): string {
  const seen = [
    photo.has_face === false ? "no face found" : null,
    photo.matches_selfie === false ? "unlike the selfie" : null,
    photo.matches_selfie === true ? "matches the selfie" : null,
  ].filter(Boolean);
  const state = photo.moderation === "pending" ? "Not yet approved" : words(photo.moderation);
  return [state.charAt(0).toUpperCase() + state.slice(1), ...seen].join(" · ");
}
