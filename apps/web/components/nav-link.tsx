"use client";

import Link, { useLinkStatus } from "next/link";
import { usePathname } from "next/navigation";

// No loading.tsx: it would hide each page behind a line that only a script can
// take away, and these pages work without scripts. The wait shows on the link.
function Waiting() {
  return useLinkStatus().pending ? (
    <span role="status" className="ml-auto pl-2 text-xs">
      Loading…
    </span>
  ) : null;
}

/** A menu item that knows whether its section is open. */
export function NavLink({ href, label, exact }: { href: string; label: string; exact?: boolean }) {
  const pathname = usePathname();
  const active = pathname === href || (!exact && pathname.startsWith(`${href}/`));
  return (
    <Link
      href={href}
      aria-current={active ? "page" : undefined}
      className="flex min-h-11 items-center rounded-chip px-2.5 text-sm hover:bg-soft aria-[current=page]:bg-ink aria-[current=page]:text-paper side:min-h-[38px]"
    >
      {label}
      <Waiting />
    </Link>
  );
}
