import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { endpoint, json, readJson } from "../_shared/http.ts";
import { deleteAccount } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  const token = req.headers.get("authorization")!.replace(/^Bearer\s+/i, "");
  return json(
    await deleteAccount(userId, await readJson(req), {
      async remove(id, evenWithDate) {
        const { data, error } = await db.rpc("delete_account", {
          p_user_id: id,
          p_even_with_date: evenWithDate,
        });
        if (error) throw fromPostgres(error);
        return data as { hard_delete_on: string };
      },
      async signOutEverywhere() {
        const { error } = await db.auth.admin.signOut(token, "global");
        if (error) throw new Error(error.message);
      },
    }),
  );
}));
