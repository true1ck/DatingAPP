// POST /functions/v1/push-send, called by pg_cron every minute while
// notifications are due.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { handlePush, type PushRow } from "./handler.ts";
import { pushFromEnv, smsFromEnv, smsNeedsTemplate } from "./providers.ts";

const db = serviceClient();
// Kept between runs, so the access token is reused.
const push = pushFromEnv();
const sms = smsFromEnv();

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "push-send");
  return await handlePush({
    async claim(limit) {
      const { data, error } = await db.rpc("claim_push", { p_limit: limit });
      if (error) throw fromPostgres(error);
      return data as PushRow[];
    },
    async record(results) {
      const { error } = await db.rpc("record_sends", { p_results: results });
      if (error) throw fromPostgres(error);
    },
    push,
    sms,
    smsNeedsTemplate: smsNeedsTemplate(),
  });
}));
