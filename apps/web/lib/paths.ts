const protectedRoots = ["/admin", "/partner"];

/** True for the role areas and everything under them. */
export function isProtectedPath(pathname: string): boolean {
  return protectedRoots.some((root) => pathname === root || pathname.startsWith(`${root}/`));
}
