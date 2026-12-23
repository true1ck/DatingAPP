// POST /functions/v1/email-send, called by pg_cron while emails are due.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { resendBaseUrl, sendViaResend } from "../_shared/resend.ts";
import { type EmailRow, handleEmail } from "./handler.ts";

const db = serviceClient();
const apiKey = Deno.env.get("RESEND_API_KEY");
const from = Deno.env.get("EMAIL_FROM");

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "email-send");
  return await handleEmail({
    async claim(limit) {
      const { data, error } = await db.rpc("claim_emails", { p_limit: limit });
      if (error) throw fromPostgres(error);
      return data as EmailRow[];
    },
    async record(results) {
      const { error } = await db.rpc("record_sends", { p_results: results });
      if (error) throw fromPostgres(error);
    },
    send: apiKey && from
      ? (to, subject, text, key) =>
        sendViaResend(
          { apiKey, from, baseUrl: resendBaseUrl() },
          { to: [to], subject, text },
          fetch,
          key,
        )
      : undefined,
  });
}));
