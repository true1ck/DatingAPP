// POST /functions/v1/engine-trigger
//   {kind: "weekly"|"manual"|"event"|"notes", city_code?, event_id?, intro_ids?, test?}
// Called by pg_cron (weekly and after an event) and by the admin review tool.
import { isCronCall } from "../_shared/cron.ts";
import { fromPostgres, requireStaff, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { handleTrigger } from "./handler.ts";

const db = serviceClient();
const url = Deno.env.get("ENGINE_URL");
const secret = Deno.env.get("ENGINE_SECRET");
const cronSecret = Deno.env.get("CRON_SECRET");

Deno.serve(endpoint((req) =>
  handleTrigger(req, {
    isCron: (r) => isCronCall(r, "engine-trigger", cronSecret),
    async requireReviewer(r) {
      await requireStaff(r, db, ["owner", "reviewer"]);
    },
    async cityExists(code) {
      const { data, error } = await db.from("cities").select("code").eq("code", code);
      if (error) throw fromPostgres(error);
      return data.length === 1;
    },
    engine: url && secret ? { url, secret } : undefined,
    fetch,
  })
));
