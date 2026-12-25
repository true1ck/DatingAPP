// POST /functions/v1/banned-faces, called by pg_cron while a ban or unban has a
// picture to keep or to drop. Never by clients.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { bannedFacesFromEnv } from "../_shared/faces.ts";
import { endpoint, json } from "../_shared/http.ts";
import { handleBannedFaces, type Job } from "./handler.ts";

const db = serviceClient();
const faces = await bannedFacesFromEnv();

async function rpc(name: string, args: Record<string, unknown>): Promise<unknown> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw fromPostgres(error);
  return data;
}

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "banned-faces");
  return json(
    await handleBannedFaces({
      faces,
      claim: async (index) => await rpc("claim_banned_faces", { p_index: index }) as Job[],
      async download(bucket, path) {
        const { data } = await db.storage.from(bucket).download(path);
        return data ? new Uint8Array(await data.arrayBuffer()) : null;
      },
      async store(path, jpeg) {
        const { error } = await db.storage.from("banned-faces")
          .upload(path, jpeg, { contentType: "image/jpeg", upsert: true });
        if (error) throw new Error(error.message);
      },
      async remove(path) {
        const { error } = await db.storage.from("banned-faces").remove([path]);
        if (error) throw new Error(error.message);
      },
      async kept(id, path, faceId) {
        await rpc("banned_face_kept", { p_id: id, p_image_path: path, p_face_id: faceId });
      },
      async failed(id) {
        await rpc("banned_face_failed", { p_id: id });
      },
      async forgotten(id) {
        await rpc("banned_face_forgotten", { p_id: id });
      },
    }),
  );
}));
