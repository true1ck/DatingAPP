import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { endpoint, json } from "../_shared/http.ts";
import { configuredApiUrl, publicBase } from "../_shared/public_url.ts";
import { requestExport } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  const base = publicBase(req.headers, await configuredApiUrl(db));
  return json(
    await requestExport(userId, base, {
      async request(id, baseUrl) {
        const { data, error } = await db.rpc("request_export", {
          p_user_id: id,
          p_base_url: baseUrl,
        });
        if (error) throw fromPostgres(error);
        return data;
      },
    }),
  );
}));
