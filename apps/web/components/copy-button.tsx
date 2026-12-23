"use client";

import { useState, useSyncExternalStore } from "react";
import { button } from "./button";

const subscribe = () => () => {};

/** Only rendered where scripts run; the text itself is always on the page. */
export function CopyButton({ text, label }: { text: string; label: string }) {
  const ready = useSyncExternalStore(subscribe, () => true, () => false);
  const [copied, setCopied] = useState(false);
  if (!ready || !navigator.clipboard) return null;
  return (
    <button
      type="button"
      className={button.quiet}
      onClick={() => navigator.clipboard.writeText(text).then(() => setCopied(true))}
    >
      <span aria-live="polite">{copied ? "Copied" : label}</span>
    </button>
  );
}
