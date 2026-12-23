import type { ReactNode } from "react";

const tones = {
  urgent: "border-danger text-danger",
  warn: "border-accent-text text-accent-text",
  quiet: "border-chip-line text-ink2",
  strong: "border-ink text-ink",
} as const;

/** A short state in words, so colour never carries it alone. */
export function Badge({ tone = "quiet", children }: { tone?: keyof typeof tones; children: ReactNode }) {
  return (
    <span className={`inline-flex items-center rounded-chip border px-2 py-0.5 text-xs font-medium whitespace-nowrap ${tones[tone]}`}>
      {children}
    </span>
  );
}
