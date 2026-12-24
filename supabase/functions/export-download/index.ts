import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { endpoint, json, readJson } from "../_shared/http.ts";
import { configuredApiUrl, publicBase } from "../_shared/public_url.ts";
import { download } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  const base = publicBase(req.headers, await configuredApiUrl(db));
  return json(
    await download(userId, await readJson(req), base, {
      async file(id, requestId) {
        const { data, error } = await db.rpc("export_file", {
          p_user_id: id,
          p_request_id: requestId,
        });
        if (error) throw fromPostgres(error);
        return data as string;
      },
      async sign(path, seconds) {
        const { data, error } = await db.storage.from("exports")
          // Copies made before they were pages are still JSON.
          .createSignedUrl(path, seconds, { download: `mila-data.${path.split(".").pop()}` });
        if (error) throw new Error(error.message);
        return data.signedUrl;
      },
    }),
  );
}));
