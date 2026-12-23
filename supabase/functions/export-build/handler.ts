// Writes the copies members asked for: one JSON file each, with links to their
// photos that work for a day.
import { rebase } from "../_shared/public_url.ts";

export const PHOTO_LINK_SECONDS = 24 * 3600;

export interface Claim {
  request_id: string;
  user_id: string;
  base_url: string | null;
}

export interface BuildDeps {
  claim(): Promise<Claim[]>;
  data(userId: string): Promise<Record<string, unknown>>;
  signPhotos(paths: string[], seconds: number): Promise<(string | null)[]>;
  upload(path: string, content: string): Promise<void>;
  finish(requestId: string, path: string | null, error: string | null): Promise<void>;
}

export async function buildExports(deps: BuildDeps): Promise<{ built: number; failed: number }> {
  let built = 0;
  let failed = 0;
  for (const claim of await deps.claim()) {
    try {
      const data = await deps.data(claim.user_id);
      await linkPhotos(data, claim.base_url, deps);
      const path = `${claim.user_id}/${claim.request_id}.json`;
      await deps.upload(path, JSON.stringify(data, null, 2));
      await deps.finish(claim.request_id, path, null);
      built++;
    } catch (error) {
      const reason = error instanceof Error ? error.message : "unknown";
      // The id only: the data itself never reaches a log.
      console.error("export_failed", claim.request_id, reason);
      await deps.finish(claim.request_id, null, reason.slice(0, 300));
      failed++;
    }
  }
  return { built, failed };
}

/** Storage paths are no use to a person; a link is. */
async function linkPhotos(
  data: Record<string, unknown>,
  baseUrl: string | null,
  deps: BuildDeps,
): Promise<void> {
  const photos = (data.photos ?? []) as Record<string, unknown>[];
  if (photos.length === 0) return;
  const links = baseUrl
    ? await deps.signPhotos(photos.map((p) => p.storage_path as string), PHOTO_LINK_SECONDS)
    : [];
  photos.forEach((photo, i) => {
    const link = links[i];
    photo.download_link = link && baseUrl ? rebase(link, baseUrl) : null;
    delete photo.storage_path;
  });
  data.photo_links = "The photo links work for 24 hours from the time this file was made.";
}
