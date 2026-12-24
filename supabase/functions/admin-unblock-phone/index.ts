// POST /functions/v1/admin-unblock-phone {phone, reason}
// Owners only, with their second factor when it is required. Not published: the
// web server calls it.
import { hmacHex } from "../_shared/crypto.ts";
import { fromPostgres, requireStaff, serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { endpoint, json, readJson } from "../_shared/http.ts";
import { unblock } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  const owner = await requireStaff(req, db, ["owner"]);
  return json(
    await unblock(await readJson(req), {
      hash: (phone) => hmacHex(requireEnv("PHONE_HASH_SECRET"), phone),
      async unblock(phone, hash, reason) {
        const { error } = await db.rpc("unblock_underage", {
          p_phone: phone,
          p_phone_hash: hash,
          p_reason: reason,
          p_by: owner,
        });
        if (error) throw fromPostgres(error);
      },
    }),
  );
}));
