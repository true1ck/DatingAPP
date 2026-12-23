// The thin ink and persimmon line showing women and men at an event, as the app
// draws it. Drawn with attributes: the script policy allows no inline styles.
// The numbers are written beside it, so nothing rests on the colours.

import type { PartnerEvent } from "@/lib/rpc/partners";

export function BalanceLine({
  counts,
  capacity,
}: {
  counts: PartnerEvent["counts"];
  capacity: number;
}) {
  const { women, men, nonbinary, going } = counts;
  // The database keeps the split back below five guests.
  if (women === null || men === null) return null;
  const total = Math.max(capacity, going, 1);
  const width = (people: number) => (people / total) * 1000;
  return (
    <svg
      viewBox="0 0 1000 6"
      preserveAspectRatio="none"
      aria-hidden="true"
      className="block h-1.5 w-full max-w-md"
    >
      <rect width="1000" height="6" className="fill-hairline" />
      <rect width={width(women)} height="6" className="fill-ink" />
      <rect x={width(women)} width={width(men)} height="6" className="fill-accent" />
      <rect x={width(women + men)} width={width(nonbinary ?? 0)} height="6" className="fill-ink3" />
      {women > 0 && men > 0 ? (
        <rect x={width(women) - 4} width="8" height="6" className="fill-paper" />
      ) : null}
    </svg>
  );
}
