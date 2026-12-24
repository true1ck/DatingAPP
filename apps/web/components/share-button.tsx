"use client";

import { useSyncExternalStore } from "react";
import { button } from "./button";

const subscribe = () => () => {};

/** The phone's own share sheet, where the browser has one. */
export function ShareButton({ url, label }: { url: string; label: string }) {
  const ready = useSyncExternalStore(
    subscribe,
    () => typeof navigator.share === "function",
    () => false,
  );
  if (!ready) return null;
  return (
    <button
      type="button"
      className={button.quiet}
      // Closing the sheet is not an error worth saying.
      onClick={() => void navigator.share({ url }).catch(() => {})}
    >
      {label}
    </button>
  );
}
