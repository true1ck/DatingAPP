/** The support inbox and privacy requests (supabase/migrations/0035_support_desk.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import type { Claim } from "./review.ts";

/** What became of a reply on the way to the person. Null where none was sent. */
export type Delivery = {
  push: "seen" | "waiting" | "delivered" | "no_phone" | "not_delivered" | null;
  /** The text that stands in for the push where no phone takes one. */
  text?: "waiting" | "sent" | "failed" | null;
  email: "waiting" | "delivered" | "not_delivered" | null;
} | null;

/** A later message in the thread, from us or from the member. */
export type SupportReply = {
  from: "mila" | "member";
  text: string;
  at: string;
  by: string | null;
  by_email: string | null;
  delivery: Delivery;
};

export type SupportItem = {
  request_id: string;
  reference: string;
  /** help, payment, safety, grievance, privacy or appeal. */
  topic: string;
  message: string;
  status: string;
  created_at: string;
  /** Null once an answer has been given. */
  respond_by: string | null;
  overdue: boolean;
  closed_at: string | null;
  /** Why it was closed without a reply. */
  close_note: string | null;
  closed_by: string | null;
  claim: Claim;
  /** Null when the account has been erased. */
  member: {
    id: string;
    first_name: string | null;
    state: string;
    phone_e164: string | null;
    email: string | null;
    suspended: boolean;
    /** Their profile was refused for good. */
    refused: boolean;
  } | null;
  replies: SupportReply[];
};

export type ExportRequest = {
  request_id: string;
  user_id: string | null;
  first_name: string | null;
  status: string;
  requested_at: string;
  completed_at: string | null;
  error: string | null;
  /** The staff member who asked for it, if it wasn't the member. */
  requested_by: string | null;
  /** Whether this viewer may fetch the file: only an owner ever may. */
  staff_can_download: boolean;
  /** A finished copy for someone who can't sign in, which an owner sends on. */
  sent_by_staff: boolean;
};

export type Deletion = {
  user_id: string;
  first_name: string | null;
  state: string;
  requested_at: string | null;
  /** A plain date, in India. */
  hard_delete_on: string;
  /** Waiting on an open safety report. */
  held: boolean;
};

export type DataRequests = {
  exports: ExportRequest[];
  deletions: Deletion[];
  erased_last_30_days: number;
};

export const supportViews = [
  { key: "all", label: "Everything", topics: null },
  { key: "grievance", label: "Grievances", topics: ["grievance"] },
  { key: "safety", label: "Safety", topics: ["safety"] },
  { key: "privacy", label: "Privacy", topics: ["privacy"] },
  { key: "appeal", label: "Appeals", topics: ["appeal"] },
  { key: "other", label: "Help and payments", topics: ["help", "payment"] },
] as const;

export type SupportView = (typeof supportViews)[number]["key"];

export function supportView(value: unknown): SupportView {
  return supportViews.find((v) => v.key === value)?.key ?? "all";
}

/** The server's order (soonest due first) is kept. */
export function inSupportView<T extends Pick<SupportItem, "topic">>(
  items: T[],
  view: SupportView,
): T[] {
  const topics: readonly string[] | null = supportViews.find((v) => v.key === view)!.topics;
  return topics ? items.filter((i) => topics.includes(i.topic)) : items;
}

const topics: Record<string, string> = {
  help: "Help",
  payment: "Payment",
  safety: "Safety",
  grievance: "Grievance",
  privacy: "Privacy",
  appeal: "Appeal",
};

export function topicWords(topic: string): string {
  return Object.hasOwn(topics, topic) ? topics[topic]! : topic;
}

const exportStates: Record<string, string> = {
  pending: "Waiting",
  processing: "Being made",
  done: "Ready",
  failed: "Failed",
};

export function exportWords(status: string): string {
  return Object.hasOwn(exportStates, status) ? exportStates[status]! : status;
}

const pushWords: Record<string, string> = {
  seen: "seen in the app",
  delivered: "sent to their phone",
  waiting: "on its way",
  no_phone: "no phone to notify: they see it when they open the app",
  not_delivered: "the notification failed",
};

const textWords: Record<string, string> = {
  sent: "texted to say there is a message",
  waiting: "text on its way",
  failed: "the text failed",
};

const emailWords: Record<string, string> = {
  delivered: "emailed",
  waiting: "email on its way",
  not_delivered: "the email failed",
};

export function deliveryWords(delivery: Delivery): string {
  // With a text sent, "no phone to notify" would not be true.
  const push = delivery?.push === "no_phone" && delivery.text ? null : delivery?.push;
  return [
    push ? pushWords[push] : null,
    delivery?.text ? textWords[delivery.text] : null,
    delivery?.email ? emailWords[delivery.email] : null,
  ]
    .filter(Boolean)
    .join(", ");
}

/** A grievance that hasn't been answered can't be closed without one. */
export function mayCloseUnanswered(item: Pick<SupportItem, "topic" | "respond_by">): boolean {
  return item.topic !== "grievance" || item.respond_by === null;
}

const messages: ErrorTable = {
  already_claimed: "A colleague is answering this. Take it over only if they aren't.",
  replied_meanwhile: "Something new arrived while you were writing. Copy your text, reload and read it.",
  reply_needed: "A grievance has to be answered before it can be closed.",
  too_short: "Write a reply.",
  too_long: "Keep it under 2000 characters.",
  not_found: "That message has already been closed.",
  reason_required: "Say why, in 5 to 500 characters.",
  not_allowed: "Your role can't do this, or it is a staff account: remove the staff role first.",
};

export function supportError(code: unknown): string | null {
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  replied: "Reply sent. The message stays open.",
  closed: "Reply sent and the message closed.",
  erasure: "Erasure ordered. It runs overnight and can't be undone.",
  closed_only: "Closed without a reply.",
  claimed: "It's yours for the next half hour. Others can see that you're answering.",
};

export function supportNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
