/**
 * The tag on a link someone followed (`?src=insta-asha`), carried on to the app
 * so that the waiting list can say where they came from. The same rule as
 * `sign_up_source` in the database.
 */
export type LinkQuery = Record<string, string | string[] | undefined>;

export function linkSource(query: LinkQuery): string | null {
  const given = query.src ?? query.utm_source;
  if (typeof given !== "string") return null;
  const tag = given.trim().toLowerCase();
  return /^[a-z0-9_.-]{1,32}$/.test(tag) && tag !== "organic" ? tag : null;
}

/** `url` with the tag on it, after whatever query it has. */
export function withSource(url: string, source: string | null): string {
  if (!source) return url;
  return `${url}${url.includes("?") ? "&" : "?"}src=${encodeURIComponent(source)}`;
}
