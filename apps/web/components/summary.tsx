import type { ReactNode } from "react";

/**
 * What opens a folded part: an arrow and underlined words, so that it looks like
 * something to press and not like a heading. Its `<details>` has the class
 * `group`, which turns the arrow.
 */
export function Summary({ children, className = "" }: { children: ReactNode; className?: string }) {
  return (
    <summary className={`flex min-h-11 cursor-pointer items-center text-sm font-medium side:min-h-9 ${className}`}>
      <span
        aria-hidden="true"
        className="mr-2.5 size-2 shrink-0 -rotate-45 border-r-2 border-b-2 border-current group-open:rotate-45"
      />
      <span className="underline underline-offset-4">{children}</span>
    </summary>
  );
}
