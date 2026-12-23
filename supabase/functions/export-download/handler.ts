// POST /functions/v1/export-download {request_id}
// A link to the member's own finished copy, good for ten minutes.
import { AppError } from "../_shared/http.ts";
import { rebase } from "../_shared/public_url.ts";

export const LINK_SECONDS = 600;

export interface DownloadDeps {
  /** The stored path, after the database has checked whose it is. */
  file(userId: string, requestId: string): Promise<string>;
  sign(path: string, seconds: number): Promise<string>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const STATUS: Record<string, number> = { not_found: 404, not_ready: 409 };

export async function download(
  userId: string,
  body: Record<string, unknown>,
  baseUrl: string | null,
  deps: DownloadDeps,
): Promise<{ url: string }> {
  const requestId = body.request_id;
  if (typeof requestId !== "string" || !uuid.test(requestId)) {
    throw new AppError("invalid_request", "That request couldn't be read.");
  }
  let path: string;
  try {
    path = await deps.file(userId, requestId);
  } catch (error) {
    if (error instanceof AppError && STATUS[error.code]) {
      throw new AppError(error.code, error.message, STATUS[error.code]);
    }
    throw error;
  }
  const link = await deps.sign(path, LINK_SECONDS);
  return { url: baseUrl ? rebase(link, baseUrl) : link };
}
