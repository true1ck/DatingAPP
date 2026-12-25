// Every minute while a copy is waiting.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint, json } from "../_shared/http.ts";
import { buildExports, type Claim } from "./handler.ts";

const db = serviceClient();

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw fromPostgres(error);
  return data as T;
}

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "export-build");
  return json(
    await buildExports({
      claim: () => rpc<Claim[]>("claim_exports", { p_limit: 5 }),
      data: (userId) => rpc("export_data_all", { p_user_id: userId }),
      async photo(path) {
        // A file that is gone leaves a gap; the rest of the copy is still made.
        const { data, error } = await db.storage.from("photos").download(path);
        if (error) return null;
        return { type: data.type, bytes: new Uint8Array(await data.arrayBuffer()) };
      },
      async upload(path, content) {
        const { error } = await db.storage.from("exports").upload(
          path,
          new Blob([content], { type: "text/html" }),
          { contentType: "text/html", upsert: true },
        );
        if (error) throw new Error(error.message);
      },
      finish: (requestId, path, error) =>
        rpc("finish_export", { p_request_id: requestId, p_file_path: path, p_error: error }),
    }),
  );
}));
