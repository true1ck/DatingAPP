// The app uploads to photos/{user}/{photo_id}.jpg, then calls this. What was
// checked (metadata removed) is what gets stored and shown.
import { type PhotoMime, sniff, stripMetadata } from "../_shared/image.ts";
import { AppError, json, readJson } from "../_shared/http.ts";
import type { PhotoCheck, PhotoModerator } from "../_shared/moderation.ts";

export interface PhotoDeps {
  requireUser(req: Request): Promise<string>;
  /** False once the member is over the daily limit. */
  consumeQuota(userId: string): Promise<boolean>;
  assertAllowed(userId: string): Promise<void>;
  existing(userId: string, photoId: string): Promise<{ moderation: string } | null>;
  findUpload(userId: string, photoId: string): Promise<string | null>;
  download(path: string): Promise<Uint8Array>;
  store(path: string, bytes: Uint8Array<ArrayBuffer>, mime: PhotoMime): Promise<void>;
  remove(paths: string[]): Promise<void>;
  loadSelfie(userId: string): Promise<Uint8Array | null>;
  register(row: {
    userId: string;
    photoId: string;
    path: string;
    position: number;
    check: PhotoCheck;
  }): Promise<{ replacedPath: string | null }>;
  moderator: PhotoModerator;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const MAX_BYTES = 8 * 1024 * 1024;

export async function handlePhoto(req: Request, deps: PhotoDeps): Promise<Response> {
  const userId = await deps.requireUser(req);
  const body = await readJson(req);
  const photoId = String(body.photo_id ?? "").toLowerCase();
  const position = body.position;
  if (
    !uuid.test(photoId) || typeof position !== "number" || !Number.isInteger(position) ||
    position < 0 || position > 5
  ) {
    throw new AppError("invalid_request", "Send photo_id and a position from 0 to 5.");
  }
  if (!(await deps.consumeQuota(userId))) {
    throw new AppError("rate_limited", "That's a lot of uploads. Try again tomorrow.", 429);
  }
  await deps.assertAllowed(userId);

  const done = await deps.existing(userId, photoId);
  if (done) return json({ moderation: done.moderation, reason: null });

  const upload = await deps.findUpload(userId, photoId);
  if (!upload) throw new AppError("not_found", "Upload the photo first.", 404);

  const rejected = async (reason: string) => {
    await deps.remove([upload]);
    return json({ moderation: "rejected", reason });
  };
  const bytes = await deps.download(upload);
  if (bytes.length > MAX_BYTES) return await rejected("too_large");
  // HEIC is refused because its location data can't be removed here.
  const mime = sniff(bytes);
  if (!mime) return await rejected("unsupported_format");
  let clean: Uint8Array<ArrayBuffer>;
  try {
    clean = stripMetadata(bytes, mime);
  } catch {
    return await rejected("unsupported_format");
  }

  const check = await deps.moderator.check({
    bytes: clean,
    mime,
    position,
    loadSelfie: () => deps.loadSelfie(userId),
  });
  if (check.decision === "rejected") return await rejected(check.reason ?? "inappropriate");

  const path = `${userId}/checked/${photoId}.${mime === "image/jpeg" ? "jpg" : "webp"}`;
  await deps.store(path, clean, mime);
  let replacedPath: string | null;
  try {
    ({ replacedPath } = await deps.register({ userId, photoId, path, position, check }));
  } catch (error) {
    await deps.remove([path]);
    throw error;
  }
  // Leftover files are private to their owner, so a failure here isn't fatal.
  await deps.remove(replacedPath ? [upload, replacedPath] : [upload])
    .catch((error) => console.error("cleanup_failed", error.message));
  return json({ moderation: check.decision, reason: null });
}
