// POST /functions/v1/verification-selfie (multipart: ref, selfie) -> {step}
import { cashfreeFromEnv } from "../_shared/cashfree.ts";
import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { bannedFacesFromEnv, screenSelfie } from "../_shared/faces.ts";
import { AppError, endpoint, json } from "../_shared/http.ts";
import { withIdempotency } from "../_shared/idempotency.ts";
import { rekognitionApi } from "../_shared/rekognition.ts";
import { applyResult } from "../_shared/results.ts";
import { type Check, MAX_SELFIE, takeSelfie } from "./handler.ts";

const db = serviceClient();
const faces = Deno.env.get("PHOTO_MODERATION") === "rekognition"
  ? async (jpeg: Uint8Array) => await (await rekognitionApi()).faceCount(jpeg)
  : undefined;
const banned = await bannedFacesFromEnv();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  // Refused before it is read into memory.
  if (Number(req.headers.get("content-length") ?? 0) > MAX_SELFIE + 4096) {
    throw new AppError("too_large", "Choose a picture under 5 MB.");
  }
  const form = await req.formData().catch(() => null);
  if (!form) throw new AppError("invalid_request", "That request couldn't be read.");

  return json(
    await withIdempotency(
      db,
      req,
      userId,
      "verification-selfie",
      () =>
        takeSelfie(form.get("ref"), form.get("selfie"), {
          async find(ref) {
            const { data, error } = await db.rpc("verification_for_selfie", {
              p_user_id: userId,
              p_ref: ref,
            });
            if (error) throw fromPostgres(error);
            return data as Check;
          },
          faces,
          async store(verificationId, jpeg) {
            const { error } = await db.storage.from("selfies")
              .upload(`${userId}/${verificationId}.jpg`, jpeg, {
                contentType: "image/jpeg",
                upsert: true,
              });
            if (error) throw new Error(error.message);
          },
          async step(ref, step) {
            const { error } = await db.rpc("verification_step", {
              p_ref: ref,
              p_step: step,
              p_selfie: true,
            });
            if (error) throw fromPostgres(error);
          },
          async fail(result) {
            await applyResult(db, result);
          },
          async checkSent(checkId) {
            const { error } = await db.rpc("selfie_check_sent", { p_check_id: checkId });
            if (error) throw fromPostgres(error);
          },
          lookAlikes: banned
            ? (selfieId, jpeg) => screenSelfie(db, banned, selfieId, jpeg)
            : undefined,
          cashfree: () => cashfreeFromEnv(),
        }),
    ),
  );
}));
