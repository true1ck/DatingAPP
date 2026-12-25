// Keeps one picture of each banned member's face aside, adds it to the
// provider's set of banned faces when there is a provider, and takes both away
// after an unban. Safe to repeat: what fails is tried again later.
import { sniff } from "../_shared/image.ts";
import type { BannedFaces } from "../_shared/moderation.ts";

export interface Job {
  id: string;
  forget: boolean;
  image_path: string | null;
  face_id: string | null;
  /** Where a picture of them may be found, best first. */
  sources: { bucket: string; path: string }[];
}

export interface BannedFacesDeps {
  claim(index: boolean): Promise<Job[]>;
  faces: BannedFaces | null;
  /** Null when the file is not there. */
  download(bucket: string, path: string): Promise<Uint8Array | null>;
  store(path: string, jpeg: Uint8Array): Promise<void>;
  remove(path: string): Promise<void>;
  kept(id: string, path: string | null, faceId: string | null): Promise<void>;
  failed(id: string): Promise<void>;
  forgotten(id: string): Promise<void>;
}

/** The provider takes JPEG up to 5 MB; anything else is passed over. */
const usable = (bytes: Uint8Array | null): bytes is Uint8Array =>
  bytes !== null && bytes.length <= 5 * 1024 * 1024 && sniff(bytes) === "image/jpeg";

async function forget(job: Job, deps: BannedFacesDeps): Promise<void> {
  if (job.face_id) {
    // Left until a provider is there to take it out again.
    if (!deps.faces) throw new Error("no photo provider to remove the face from");
    await deps.faces.removeBanned(job.face_id);
  }
  if (job.image_path) await deps.remove(job.image_path);
  await deps.forgotten(job.id);
}

/** The first picture of theirs, and with a provider the first with a face. */
async function keep(job: Job, deps: BannedFacesDeps): Promise<void> {
  let plain: Uint8Array | null = null;
  for (const source of job.sources) {
    const bytes = await deps.download(source.bucket, source.path);
    if (!usable(bytes)) continue;
    plain ??= bytes;
    const faceId = deps.faces ? await deps.faces.addBanned(bytes, job.id) : null;
    if (deps.faces && !faceId) continue;
    const path = `${job.id}.jpg`;
    await deps.store(path, bytes);
    await deps.kept(job.id, path, faceId);
    return;
  }
  if (!plain) throw new Error("no picture to keep");
  // The provider saw no face in any: still there for staff to look at.
  const path = `${job.id}.jpg`;
  await deps.store(path, plain);
  await deps.kept(job.id, path, null);
}

/** Kept before there was a provider. */
async function add(job: Job, path: string, deps: BannedFacesDeps): Promise<void> {
  const bytes = await deps.download("banned-faces", path);
  if (!usable(bytes) || !deps.faces) throw new Error("the kept picture can't be read");
  await deps.kept(job.id, null, await deps.faces.addBanned(bytes, job.id));
}

export async function handleBannedFaces(
  deps: BannedFacesDeps,
): Promise<{ claimed: number; done: number }> {
  const jobs = await deps.claim(deps.faces !== null);
  let done = 0;
  for (const job of jobs) {
    try {
      if (job.forget) await forget(job, deps);
      else if (job.image_path) await add(job, job.image_path, deps);
      else await keep(job, deps);
      done++;
    } catch (error) {
      console.error("banned_face_failed", error instanceof Error ? error.message : "");
      await deps.failed(job.id);
    }
  }
  return { claimed: jobs.length, done };
}
