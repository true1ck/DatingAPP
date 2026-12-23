/**
 * Event pictures are in a public bucket. Their address is always built on the
 * API address browsers use: the one the database works out can be the server's
 * own, inside the deployment.
 */
const PREFIX = "/storage/v1/object/public/";

export function eventImageUrl(publicUrl: string, path: string): string {
  return `${publicUrl.replace(/\/$/, "")}${PREFIX}event-assets/${path}`;
}

/** The same picture as `url` points to, on the public API address. */
export function onPublicApi(publicUrl: string, url: string): string | null {
  const at = url.indexOf(PREFIX);
  return at < 0 ? null : `${publicUrl.replace(/\/$/, "")}${url.slice(at)}`;
}
