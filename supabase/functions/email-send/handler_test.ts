import { assertEquals } from "@std/assert";
import type { SendRecord } from "../push-send/handler.ts";
import { type EmailDeps, type EmailRow, handleEmail } from "./handler.ts";

const row = (id: string, email: string | null = "a@example.test"): EmailRow => ({
  id,
  kind: "date_booked",
  subject: "Your date is booked",
  text: "Open Mila.",
  email,
});

async function run(rows: EmailRow[], send?: EmailDeps["send"]) {
  const records: SendRecord[] = [];
  const response = await handleEmail({
    claim: () => Promise.resolve(rows),
    record: (results) => {
      records.push(...results);
      return Promise.resolve();
    },
    send,
  });
  return { records, totals: await response.json() };
}

Deno.test("sends each email once, with the row as the repeat guard", async () => {
  const sent: string[][] = [];
  const { records, totals } = await run([row("1"), row("2", null)], (to, subject, _text, key) => {
    sent.push([to, subject, key]);
    return Promise.resolve();
  });
  assertEquals(sent, [["a@example.test", "Your date is booked", "1"]]);
  assertEquals(records, [
    { id: "1", result: "done" },
    { id: "2", result: "done", error: "no_email_address" },
  ]);
  assertEquals(totals, { claimed: 2, done: 2, retry: 0 });
});

Deno.test("without a provider the row is closed and says so", async () => {
  const { records } = await run([row("1")]);
  assertEquals(records, [{ id: "1", result: "done", error: "no_email_provider" }]);
});

Deno.test("a failed send is retried", async () => {
  const { records } = await run([row("1")], () => Promise.reject(new Error("resend: 500")));
  assertEquals(records, [{ id: "1", result: "retry", error: "email_failed" }]);
});
