/** What reviewers sent to the safety team and what became of it (`admin_sent_to_safety`). */

export type SentToSafety = {
  report_id: string;
  user_id: string | null;
  /** The held items sent with it, by their place in the edits queue. */
  queue_ids: string[];
  first_name: string | null;
  category: string;
  sent_at: string;
  sent_by: string | null;
  /** The viewer sent it. */
  mine: boolean;
  open: boolean;
  /** The first word of the decision: dismiss, warn, suspend, ban or underage. */
  decision: string | null;
  decided_at: string | null;
  decided_by: string | null;
};

const decided: Readonly<Record<string, string>> = {
  dismiss: "Safety dismissed it",
  warn: "Safety sent them a warning",
  suspend: "Safety suspended them",
  ban: "Safety banned them",
  underage: "Safety closed the account as under age",
};

export function safetyOutcome(item: Pick<SentToSafety, "open" | "decision">): string {
  if (item.open) return "With the safety team";
  const decision = item.decision ?? "";
  return Object.hasOwn(decided, decision) ? decided[decision]! : "Safety closed it";
}

/** The closed concerns about one member, latest first as the list is. */
export function decidedAbout(items: SentToSafety[], userId: string): SentToSafety[] {
  return items.filter((item) => item.user_id === userId && !item.open);
}
