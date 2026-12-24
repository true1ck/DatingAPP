/** The support inbox and privacy requests (supabase/migrations/0026_privacy.sql). */
import { errorText, type ErrorTable } from "../errors.ts";

export type SupportReply = { text: string; at: string; by: string | null };

export type SupportItem = {
  request_id: string;
  reference: string;
  /** help, payment, safety, grievance or privacy. */
  topic: string;
  message: string;
  status: string;
  created_at: string;
  /** Null once an answer has been given. */
  respond_by: string | null;
  overdue: boolean;
  /** Null when the account has been erased. */
  member: {
    id: string;
    first_name: string | null;
    state: string;
    phone_e164: string | null;
    email: string | null;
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

const messages: ErrorTable = {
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
};

export function supportNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
