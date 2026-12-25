// The banned faces, wherever a selfie is taken in. They exist only with a photo
// provider (PHOTO_MODERATION=rekognition); without one staff compare by eye.
import type { SupabaseClient } from "@supabase/supabase-js";
import { fromPostgres } from "./db.ts";
import type { BannedFaces } from "./moderation.ts";
import { rekognitionApi } from "./rekognition.ts";
import { type Env, processEnv } from "./stage.ts";

export async function bannedFacesFromEnv(env: Env = processEnv): Promise<BannedFaces | null> {
  return env("PHOTO_MODERATION") === "rekognition" ? await rekognitionApi() : null;
}

/**
 * Compares a selfie (of a verification or a selfie check) with the banned set
 * and notes what matched, in place of what an earlier picture matched. How many
 * banned accounts it looks like.
 */
export async function screenSelfie(
  db: SupabaseClient,
  faces: BannedFaces,
  selfieId: string,
  jpeg: Uint8Array,
): Promise<number> {
  const found = await faces.searchBanned(jpeg);
  const { data, error } = await db.rpc("record_face_matches", {
    p_selfie_id: selfieId,
    p_matches: found.map((m) => ({ face_id: m.faceId, similarity: m.similarity })),
  });
  if (error) throw fromPostgres(error);
  return data as number;
}
