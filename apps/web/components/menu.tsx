"use client";

import { usePathname } from "next/navigation";
import type { ReactNode } from "react";

/** The small-screen menu. Opens without scripts; closes when you move on. */
export function Menu({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  return (
    <details key={pathname} className="group">
      <summary className="flex min-h-11 cursor-pointer list-none items-center rounded-chip border border-chip-line px-3.5 text-sm font-medium [&::-webkit-details-marker]:hidden">
        Menu
      </summary>
      <div className="absolute inset-x-0 top-full z-20 border-b border-ink bg-paper px-4 py-3">
        {children}
      </div>
    </details>
  );
}
