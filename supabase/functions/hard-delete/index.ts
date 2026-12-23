// Nightly.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { removeMemberFiles } from "../_shared/files.ts";
import { endpoint, json } from "../_shared/http.ts";
import { eraseDue } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "hard-delete");
  return json(
    await eraseDue({
      async claim() {
        const { data, error } = await db.rpc("claim_erasures", { p_limit: 50 });
        if (error) throw fromPostgres(error);
        return data as string[];
      },
      removeFiles: (userId) => removeMemberFiles(db, userId),
      async erase(userId) {
        const { error } = await db.rpc("erase_member", { p_user_id: userId });
        if (error) throw fromPostgres(error);
      },
    }),
  );
}));
