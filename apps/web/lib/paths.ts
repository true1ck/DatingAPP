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
