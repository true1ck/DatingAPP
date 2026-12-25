/** Telling members of a breach (supabase/migrations/0300_breach_notices.sql). */
import { errorText, type ErrorTable } from "../errors.ts";

export type BreachPreview = {
  members: number;
  texts: number;
  emails: number;
  devices: number;
  /** Lines of a pasted list that name nobody, the first twenty. */
  unmatched: string[];
  unmatched_count: number;
  /** Added under the message, so that readers know whom to ask. */
  contact_line: string;
  /** Whether the text message has its registered template id. */
  sms_template: boolean;
};

type Sent = { sent: number; failed: number; waiting: number; why: string[] };

export type BreachNotice = {
  id: string;
  subject: string;
  message: string;
  everyone: boolean;
  members: number;
  texts: number;
  emails: number;
  at: string;
  by: string | null;
  /** Null once the rows it counts have been cleared away. */
  delivery: {
    read: number;
    push: { sent: number; waiting: number };
    sms: Sent;
    email: Sent;
  } | null;
};

/** What was pasted, a member to a line or between commas. */
export function splitPeople(typed: string): string[] {
  return typed
    .split(/[\n,;]+/)
    .map((line) => line.trim())
    .filter(Boolean);
}

const count = (n: number, one: string, many = `${one}s`) =>
  `${n.toLocaleString("en-IN")} ${n === 1 ? one : many}`;

/** What sending will reach, said before it is done. */
export function previewLines(preview: BreachPreview): string[] {
  return [
    `${count(preview.members, "member")} will find it in the app.`,
    `${count(preview.devices, "has a phone", "have a phone")} that takes a notification.`,
    `${count(preview.texts, "text message")} will be sent.`,
    `${count(preview.emails, "email")} will be sent, to those who gave an address.`,
  ];
}

/** What to put right, or to know, before sending. */
export function previewWarnings(preview: BreachPreview): string[] {
  const warnings: string[] = [];
  if (!preview.sms_template) {
    warnings.push(
      "The text message has no template id, so with MSG91 no text would go. Register it and set SMS_TEMPLATE_BREACH_NOTICE; you can send the texts again afterwards.",
    );
  }
  if (!preview.contact_line) {
    warnings.push(
      "No privacy or support address is set, so the message doesn't say whom to ask. Write one into it.",
    );
  }
  if (preview.unmatched_count > 0) {
    const more = preview.unmatched_count - preview.unmatched.length;
    warnings.push(
      `${count(preview.unmatched_count, "line names", "lines name")} nobody here: ${preview.unmatched.join(", ")}${more > 0 ? ` and ${more} more` : ""}.`,
    );
  }
  return warnings;
}

/**
 * What was shown, so that only that is sent: a change to the words or to the
 * list, or someone joining since, shows it again.
 */
export function seenKey(
  subject: string,
  message: string,
  people: string[] | null,
  preview: BreachPreview,
): string {
  return JSON.stringify([subject, message, people, preview.members, preview.emails]);
}

const reasons: Record<string, string> = {
  sms_failed: "the text service refused or did not answer",
  sms_not_configured: "no text service is set up",
  sms_no_template: "no template id",
  email_failed: "the email service refused or did not answer",
  no_email_provider: "no email service is set up",
  no_phone: "no number",
  stale: "it waited too long",
};

function way(name: string, s: Sent): string {
  const why = s.why.map((code) => reasons[code] ?? code).join(", ");
  return [
    `${name}: ${s.sent} sent`,
    s.waiting > 0 ? `${s.waiting} waiting` : null,
    s.failed > 0 ? `${s.failed} failed (${why})` : null,
  ]
    .filter(Boolean)
    .join(", ");
}

/** How far a sent notice got. */
export function deliveryLines(notice: BreachNotice): string[] {
  const d = notice.delivery;
  if (!d) {
    return [
      `Queued for ${count(notice.members, "member")}. The record of each delivery is cleared after 90 days.`,
    ];
  }
  return [
    `In the app: ${count(notice.members, "member")}, ${d.read} read. Notifications delivered: ${d.push.sent}${d.push.waiting > 0 ? `, ${d.push.waiting} waiting` : ""}.`,
    way("Texts", d.sms),
    ...(notice.emails > 0 ? [way("Emails", d.email)] : []),
  ];
}

export function hasFailures(notice: BreachNotice): boolean {
  const d = notice.delivery;
  return !!d && d.sms.failed + d.email.failed > 0;
}

const errors: ErrorTable = {
  bad_subject: "Give a title of 5 to 80 characters.",
  bad_message: "Write 40 to 1,500 characters (fewer in scripts other than English).",
  nobody: "Nobody on that list has an account here.",
  too_many: "Send to at most 100,000 lines at a time.",
  already_sent: "That notice has just been sent. See it below.",
};

export function breachError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Readonly<Record<string, string>> = {
  sent: "Sent. Texts and notifications go within minutes; emails at 15 a minute.",
  retried: "Trying the failed ones again.",
  none: "Nothing had failed.",
};

export function breachNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
