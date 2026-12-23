// An event as hosts and staff read it.

import type { ReactNode } from "react";

/** Short facts, each with its name. */
export function Terms({ items }: { items: [string, ReactNode][] }) {
  return (
    <dl className="grid max-w-prose grid-cols-1 gap-x-4 text-sm wide:grid-cols-[9rem_minmax(0,1fr)] wide:gap-y-1">
      {items.map(([name, value]) => (
        <div key={name} className="mt-2 wide:contents">
          <dt className="text-xs text-ink2 wide:pt-0.5">{name}</dt>
          <dd className="break-words">{value}</dd>
        </div>
      ))}
    </dl>
  );
}

export function EventPicture({ src, title }: { src: string; title: string }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element -- a public picture, shown as it is stored
    <img
      src={src}
      alt={`Picture of ${title}`}
      className="max-h-64 max-w-full rounded-thumb bg-soft object-cover"
    />
  );
}
