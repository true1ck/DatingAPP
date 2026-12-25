// POST /functions/v1/verification-webhook. Three callers, each proved its own
// way: the sandbox (signed result), Cashfree (a nudge, not believed) and the
// database's schedule (signed).
import { cashfreeFromEnv } from "../_shared/cashfree.ts";
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { bannedFacesFromEnv, screenSelfie } from "../_shared/faces.ts";
import { endpoint, json } from "../_shared/http.ts";
import { applyResult } from "../_shared/results.ts";
import { eraseUnderage } from "../_shared/underage.ts";
import { providerFromEnv, sandboxFromEnv } from "../_shared/verification.ts";
import { handleWebhook } from "./handler.ts";
import { sweep, type SweepDeps, type Waiting } from "./sweep.ts";

const db = serviceClient();
const cashfree = cashfreeFromEnv();
const banned = await bannedFacesFromEnv();

async function storeSelfie(userId: string, verificationId: string, jpeg: Uint8Array) {
  const { error } = await db.storage.from("selfies")
    .upload(`${userId}/${verificationId}.jpg`, jpeg, {
      contentType: "image/jpeg",
      upsert: true,
    });
  if (error) throw new Error(error.message);
}

const sweepDeps: SweepDeps = {
  async claim() {
    const { data, error } = await db.rpc("claim_verification_checks", { p_limit: 20 });
    if (error) throw fromPostgres(error);
    return data as Waiting[];
  },
  cashfree,
  async loadSelfie(userId, verificationId) {
    const { data } = await db.storage.from("selfies").download(`${userId}/${verificationId}.jpg`);
    return data ? new Uint8Array(await data.arrayBuffer()) : null;
  },
  async step(ref, step, state) {
    const { error } = await db.rpc("verification_step", {
      p_ref: ref,
      p_step: step,
      p_state: state ?? null,
    });
    if (error) throw fromPostgres(error);
  },
  async decide(result) {
    const applied = await applyResult(db, result);
    if (applied.outcome === "underage" && applied.user_id) {
      await eraseUnderage(db, applied.user_id);
    }
  },
};

Deno.serve(endpoint(async (req) => {
  if (req.headers.has("x-cron-signature") || req.headers.has("x-cron-secret")) {
    await requireCron(req, "verification-webhook");
    return json(await sweep(sweepDeps));
  }
  if (cashfree && !req.headers.has("x-sandbox-signature")) {
    await sweep(sweepDeps);
    return json({ ok: true });
  }
  return await handleWebhook(req, {
    // The sandbox: refused outside local and CI.
    provider: Deno.env.get("VERIFICATION_PROVIDER") ? providerFromEnv() : sandboxFromEnv(),
    apply: (result) => applyResult(db, result),
    eraseUnderage: (userId) => eraseUnderage(db, userId),
    storeSelfie,
    screen: banned
      ? async (result) => {
        if (!result.passed || !result.selfie) return false;
        const { data, error } = await db.from("verifications").select("id,user_id")
          .match({ provider_ref: result.ref, status: "pending" }).maybeSingle();
        if (error) throw new Error(error.message);
        if (!data || await screenSelfie(db, banned, data.id, result.selfie) === 0) return false;
        await storeSelfie(data.user_id, data.id, result.selfie);
        const moved = await db.rpc("verification_step", {
          p_ref: result.ref,
          p_step: "call",
          p_selfie: true,
        });
        if (moved.error) throw fromPostgres(moved.error);
        return true;
      }
      : undefined,
  });
}));
