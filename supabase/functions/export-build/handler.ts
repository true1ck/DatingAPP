// Writes the copies members asked for: one page each, with their photos in it.
import { page, type Picture } from "./page.ts";

export interface Claim {
  request_id: string;
  user_id: string;
}

export interface BuildDeps {
  claim(): Promise<Claim[]>;
  data(userId: string): Promise<Record<string, unknown>>;
  /** Null for a photo whose file is gone. */
  photo(path: string): Promise<Picture | null>;
  upload(path: string, content: string): Promise<void>;
  finish(requestId: string, path: string | null, error: string | null): Promise<void>;
}

export async function buildExports(deps: BuildDeps): Promise<{ built: number; failed: number }> {
  let built = 0;
  let failed = 0;
  for (const claim of await deps.claim()) {
    try {
      const data = await deps.data(claim.user_id);
      const pictures = await takePhotos(data, deps);
      const path = `${claim.user_id}/${claim.request_id}.html`;
      await deps.upload(path, page(data, pictures));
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

/** Storage paths are no use to a person; the pictures themselves are. */
async function takePhotos(
  data: Record<string, unknown>,
  deps: BuildDeps,
): Promise<(Picture | null)[]> {
  const pictures: (Picture | null)[] = [];
  for (const photo of (data.photos ?? []) as Record<string, unknown>[]) {
    pictures.push(await deps.photo(photo.storage_path as string));
    delete photo.storage_path;
  }
  return pictures;
}
