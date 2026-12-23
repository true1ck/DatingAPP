// POST /functions/v1/ops-alert, called by pg_cron while an alert is due.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { channelsFromEnv } from "./channels.ts";
import { type Alert, handleOpsAlert } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "ops-alert");
  return handleOpsAlert({
    async claim() {
      const { data, error } = await db.rpc("claim_alerts", { p_limit: 20 });
      if (error) throw fromPostgres(error);
      return data as Alert[];
    },
    async record(id, delivered) {
      const { error } = await db.rpc("record_alert_send", { p_id: id, p_delivered: delivered });
      if (error) throw fromPostgres(error);
    },
    channels: channelsFromEnv(),
  });
}));
