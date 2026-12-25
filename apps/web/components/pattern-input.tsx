"use client";

import type { ComponentProps } from "react";

/**
 * A box with a pattern that says in words what it wants. The browser's own
 * "Please match the requested format" says nothing.
 */
export function PatternInput({
  message,
  ...props
}: Omit<ComponentProps<"input">, "onInput" | "title"> & { message: string }) {
  return (
    <input
      {...props}
      title={message}
      onInput={(event) => {
        const box = event.currentTarget;
        box.setCustomValidity("");
        if (box.validity.patternMismatch) box.setCustomValidity(message);
      }}
    />
  );
}
