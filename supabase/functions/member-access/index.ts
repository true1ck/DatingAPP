// POST /functions/v1/member-access, called by the database after a ban, unban or
// under-age finding and by pg_cron while one is still waiting. Never by clients.
import { requireCron } from "../_shared/cron.ts";
import { hmacHex } from "../_shared/crypto.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { endpoint } from "../_shared/http.ts";
import { eraseUnderage } from "../_shared/underage.ts";
import { type Change, handleMemberAccess } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "member-access");
  return handleMemberAccess({
    async claim() {
      const { data, error } = await db.rpc("claim_access_changes", { p_limit: 20 });
      if (error) throw fromPostgres(error);
      return data as Change[];
    },
    async setBanned(userId, banned) {
      // A hundred years, or lifted. Auth then refuses sign-in and refresh.
      const { error } = await db.auth.admin.updateUserById(userId, {
        ban_duration: banned ? "876000h" : "none",
      });
      if (error && error.status !== 404) throw new Error(error.message);
    },
    hashPhone: (phone) => hmacHex(requireEnv("PHONE_HASH_SECRET"), phone),
    eraseUnderage: (userId) => eraseUnderage(db, userId),
    async record(id, ok, phoneHash, message) {
      const { error } = await db.rpc("record_access_change", {
        p_id: id,
        p_ok: ok,
        p_phone_hash: phoneHash,
        p_error: message,
      });
      if (error) throw fromPostgres(error);
    },
  });
}));
