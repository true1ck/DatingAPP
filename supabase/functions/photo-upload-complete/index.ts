// POST /functions/v1/photo-upload-complete {photo_id, position}
//   -> {moderation: "approved" | "pending" | "rejected", reason}
import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { automaticModerator, manualModerator } from "../_shared/moderation.ts";
import { rekognitionApi } from "../_shared/rekognition.ts";
import { handlePhoto } from "./handler.ts";

const db = serviceClient();
const photos = () => db.storage.from("photos");

const moderator = Deno.env.get("PHOTO_MODERATION") === "rekognition"
  ? automaticModerator(await rekognitionApi())
  : manualModerator;

Deno.serve(endpoint((req) =>
  handlePhoto(req, {
    requireUser: (r) => requireUser(r, db),
    moderator,
    async consumeQuota(userId) {
      const { data, error } = await db.rpc("consume_rate_limit", {
        p_user_id: userId,
        p_bucket: "photo_upload",
        p_limit: 30,
        p_window_seconds: 86400,
      });
      if (error) throw new Error(error.message);
      return data === true;
    },
    async assertAllowed(userId) {
      const { error } = await db.rpc("photo_upload_allowed", { p_user_id: userId });
      if (error) throw fromPostgres(error);
    },
    async existing(userId, photoId) {
      const { data, error } = await db.from("photos").select("moderation")
        .match({ id: photoId, user_id: userId }).maybeSingle();
      if (error) throw new Error(error.message);
      return data;
    },
    async findUpload(userId, photoId) {
      const { data, error } = await photos().list(userId, { search: photoId });
      if (error) throw new Error(error.message);
      const file = data?.find((f) => f.id && f.name.startsWith(`${photoId}.`));
      return file ? `${userId}/${file.name}` : null;
    },
    async download(path) {
      const { data, error } = await photos().download(path);
      if (error) throw new Error(error.message);
      return new Uint8Array(await data.arrayBuffer());
    },
    async store(path, bytes, mime) {
      const { error } = await photos().upload(path, bytes, { contentType: mime, upsert: true });
      if (error) throw new Error(error.message);
    },
    async remove(paths) {
      const { error } = await photos().remove(paths);
      if (error) throw new Error(error.message);
    },
    async loadSelfie(userId) {
      const passed = await db.from("verifications").select("id")
        .match({ user_id: userId, status: "passed" }).is("selfie_deleted_at", null)
        .order("completed_at", { ascending: false }).limit(1).maybeSingle();
      if (passed.error) throw new Error(passed.error.message);
      if (!passed.data) return null;
      const { data } = await db.storage.from("selfies")
        .download(`${userId}/${passed.data.id}.jpg`);
      return data ? new Uint8Array(await data.arrayBuffer()) : null;
    },
    async register({ userId, photoId, path, position, check }) {
      const { data, error } = await db.rpc("register_photo", {
        p_user_id: userId,
        p_photo_id: photoId,
        p_path: path,
        p_position: position,
        p_moderation: check.decision,
        p_has_face: check.hasFace,
        p_matches_selfie: check.matchesSelfie,
        p_labels: check.labels,
      });
      if (error) throw fromPostgres(error);
      return { replacedPath: data.replaced_path };
    },
  })
));
