// Sends the receipts and notices that go by email. Members sign in by phone,
// so many have no address, and the app's list is always the other copy.
import { json } from "../_shared/http.ts";
import type { SendRecord } from "../push-send/handler.ts";

export interface EmailRow {
  id: string;
  kind: string;
  subject: string;
  text: string;
  email: string | null;
}

export interface EmailDeps {
  claim(limit: number): Promise<EmailRow[]>;
  record(results: SendRecord[]): Promise<void>;
  /** Left out when no email provider is configured. */
  send?: (to: string, subject: string, text: string, key: string) => Promise<void>;
}

async function deliver(row: EmailRow, send: EmailDeps["send"]): Promise<SendRecord> {
  if (!send) return { id: row.id, result: "done", error: "no_email_provider" };
  if (!row.email) return { id: row.id, result: "done", error: "no_email_address" };
  try {
    await send(row.email, row.subject, row.text, row.id);
    return { id: row.id, result: "done" };
  } catch (error) {
    console.error("email_send_failed", error instanceof Error ? error.message : "");
    return { id: row.id, result: "retry", error: "email_failed" };
  }
}

export async function handleEmail(deps: EmailDeps): Promise<Response> {
  const rows = await deps.claim(20);
  const totals = { claimed: rows.length, done: 0, retry: 0 };
  // One at a time: the provider limits how fast it takes them.
  for (const row of rows) {
    const result = await deliver(row, deps.send);
    totals[result.result] += 1;
    await deps.record([result]);
  }
  return json(totals);
}
