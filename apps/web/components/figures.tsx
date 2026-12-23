import type { ReactNode } from "react";

type Figure = { value: ReactNode; label: string; note?: string; urgent?: boolean };

/** Numbers in serif between an ink rule and a hairline. */
export function Figures({ items }: { items: Figure[] }) {
  return (
    <dl className="grid grid-cols-[repeat(auto-fit,minmax(8.5rem,1fr))] border-t border-b border-t-ink border-b-hairline">
      {items.map((item) => (
        <div key={item.label} className="flex flex-col py-3.5 pr-4">
          <dt className="order-2 text-xs text-ink2">{item.label}</dt>
          <dd
            className={`order-1 font-serif text-[40px] leading-none tabular-nums ${item.urgent ? "text-accent-text" : ""}`}
          >
            {item.value}
          </dd>
          {item.note ? <dd className="order-3 text-xs text-ink2">{item.note}</dd> : null}
        </div>
      ))}
    </dl>
  );
}
