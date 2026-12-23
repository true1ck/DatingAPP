// The provider calls this; it authenticates with its signature, not a member JWT.
import { hmacHex } from "../_shared/crypto.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { endpoint } from "../_shared/http.ts";
import { providerFromEnv } from "../_shared/verification.ts";
import { handleWebhook } from "./handler.ts";

const db = serviceClient();

async function removeFolder(bucket: string, folder: string): Promise<void> {
  const { data, error } = await db.storage.from(bucket).list(folder, { limit: 1000 });
  if (error) throw new Error(error.message);
  const files = (data ?? []).filter((f) => f.id).map((f) => `${folder}/${f.name}`);
  if (files.length === 0) return;
  const removed = await db.storage.from(bucket).remove(files);
  if (removed.error) throw new Error(removed.error.message);
}

Deno.serve(endpoint((req) =>
  handleWebhook(req, {
    provider: providerFromEnv(),
    async apply(r) {
      const { data, error } = await db.rpc("apply_verification_result", {
        p_provider_ref: r.ref,
        p_passed: r.passed,
        p_liveness: r.liveness,
        p_face_score: r.faceScore,
        p_name_match: r.nameMatch,
        p_dob: r.dob,
        p_doc_last4: r.docLast4,
        p_legal_name: r.legalName,
        p_gender: r.gender,
        p_failure_reason: r.failureReason,
      });
      if (error) throw fromPostgres(error);
      return data;
    },
    async eraseUnderage(userId) {
      const details = await db.from("private_details").select("phone_e164")
        .eq("user_id", userId).maybeSingle();
      if (details.error) throw new Error(details.error.message);
      if (details.data) {
        // The same hash auth-send-sms looks up before sending a code.
        const { error } = await db.rpc("record_underage", {
          p_user_id: userId,
          p_phone_hash: await hmacHex(requireEnv("PHONE_HASH_SECRET"), details.data.phone_e164),
        });
        if (error) throw fromPostgres(error);
      }
      await removeFolder("photos", userId);
      await removeFolder("photos", `${userId}/checked`);
      await removeFolder("selfies", userId);
      const { error } = await db.auth.admin.deleteUser(userId);
      if (error && error.status !== 404) throw new Error(error.message);
    },
    async storeSelfie(userId, verificationId, jpeg) {
      const { error } = await db.storage.from("selfies")
        .upload(`${userId}/${verificationId}.jpg`, jpeg, {
          contentType: "image/jpeg",
          upsert: true,
        });
      if (error) throw new Error(error.message);
    },
  })
));
