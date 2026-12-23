// POST /functions/v1/chat-screen, called by pg_cron while messages wait to be
// checked, which happens only when app_config chat_ai_screening is true.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { classifierFromEnv } from "./classify.ts";
import { handleScreen, type ScreenItem } from "./handler.ts";

const db = serviceClient();
const classify = classifierFromEnv();

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "chat-screen");
  return await handleScreen({
    async claim(limit) {
      const { data, error } = await db.rpc("claim_chat_screen", { p_limit: limit });
      if (error) throw fromPostgres(error);
      return data as ScreenItem[];
    },
    async record(messageId, verdict) {
      const { error } = await db.rpc("record_chat_screen", {
        p_message_id: messageId,
        p_verdict: verdict,
      });
      if (error) throw fromPostgres(error);
    },
    classify,
  });
}));
