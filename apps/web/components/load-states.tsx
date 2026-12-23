"use client";

import Link from "next/link";
import { button } from "./button";

/** Nothing about what went wrong is shown; the server log has it. */
export function Failed({ reset }: { reset: () => void }) {
  return (
    <div role="alert" className="mx-auto max-w-md space-y-4 p-6">
      <h1 className="font-serif text-[36px] leading-none">That didn&apos;t load</h1>
      <p>Try again. If it keeps happening, tell whoever runs Mila.</p>
      <button type="button" className={button.quiet} onClick={reset}>
        Try again
      </button>
    </div>
  );
}

export function Missing({ home }: { home: string }) {
  return (
    <div className="mx-auto max-w-md space-y-4 p-6">
      <h1 className="font-serif text-[36px] leading-none">Page not found</h1>
      <p>There is nothing at this address.</p>
      <Link href={home} className={button.quiet}>
        Go to the start
      </Link>
    </div>
  );
}
