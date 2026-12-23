// POST /functions/v1/engine-trigger
//   {kind: "weekly"|"manual"|"event"|"notes", city_code?, event_id?, intro_ids?, test?}
// Called by pg_cron (weekly and after an event) and by the admin review tool.
import { safeEqual } from "../_shared/crypto.ts";
import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { AppError, endpoint } from "../_shared/http.ts";
import { handleTrigger } from "./handler.ts";

const db = serviceClient();
const url = Deno.env.get("ENGINE_URL");
const secret = Deno.env.get("ENGINE_SECRET");
const cronSecret = Deno.env.get("CRON_SECRET");

Deno.serve(endpoint((req) =>
  handleTrigger(req, {
    isCron: (r) => !!cronSecret && safeEqual(r.headers.get("x-cron-secret") ?? "", cronSecret),
    async requireReviewer(r) {
      const userId = await requireUser(r, db);
      const { data, error } = await db.from("staff_roles").select("role")
        .eq("user_id", userId).is("revoked_at", null).in("role", ["owner", "reviewer"]);
      if (error) throw fromPostgres(error);
      if (data.length === 0) throw new AppError("not_allowed", "Your role can't do this.", 403);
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
