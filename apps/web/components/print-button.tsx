"use client";

import { useSyncExternalStore } from "react";
import { button } from "./button";

const subscribe = () => () => {};

/** Only where scripts run; the browser's own print does the same. */
export function PrintButton({ label }: { label: string }) {
  const ready = useSyncExternalStore(subscribe, () => true, () => false);
  if (!ready) return null;
  return (
    <button type="button" className={`${button.quiet} print:hidden`} onClick={() => window.print()}>
      {label}
    </button>
  );
}
