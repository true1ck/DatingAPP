const protectedRoots = ["/admin", "/partner", "/home"];
/** Pages that read or write the session, but don't require one. */
const signInRoots = ["/login", "/no-access", "/auth"];

function under(pathname: string, roots: string[]) {
  return roots.some((root) => pathname === root || pathname.startsWith(`${root}/`));
}

/** True for the role areas and everything under them. */
export function isProtectedPath(pathname: string): boolean {
  return under(pathname, protectedRoots);
}

/** False for public pages, which never read the session cookie. */
export function usesSession(pathname: string): boolean {
  return isProtectedPath(pathname) || under(pathname, signInRoots);
}

/**
 * A server action sent from a staff page. It is let through without a session,
 * so that the action itself can say "you've been signed out": a redirect here
 * reaches the browser as a failed request. Every such action checks first.
 */
export function isStaffAction(
  pathname: string,
  method: string,
  headers: { has(name: string): boolean },
): boolean {
  return method === "POST" && headers.has("next-action") && under(pathname, ["/admin"]);
}
