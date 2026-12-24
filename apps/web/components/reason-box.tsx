"use client";

import { useId, useRef, useState } from "react";
import { button, input } from "./button";

type Props = {
  name: string;
  label: string;
  maxLength: number;
  /** Starting points. Each is added after what is already typed. */
  ready: readonly { key: string; label: string; text: string }[];
};

/** A text box with ready-made lines to add to it. */
export function ReasonBox({ name, label, maxLength, ready }: Props) {
  const box = useRef<HTMLTextAreaElement>(null);
  const [length, setLength] = useState(0);
  const id = useId();

  const add = (text: string) => {
    const field = box.current;
    if (!field) return;
    const typed = field.value.trim();
    field.value = (typed ? `${typed} ${text}` : text).slice(0, maxLength);
    setLength(field.value.length);
    field.focus();
  };

  return (
    <div className="space-y-2">
      <div className="flex flex-wrap items-center gap-2">
        <span className="text-xs text-ink2">Ready-made reasons</span>
        {ready.map((reason) => (
          <button key={reason.key} type="button" className={button.quiet} onClick={() => add(reason.text)}>
            {reason.label}
          </button>
        ))}
      </div>
      <div>
        <label htmlFor={id} className="mb-1 block text-xs font-medium text-ink2">
          {label}
        </label>
        <textarea
          id={id}
          ref={box}
          name={name}
          maxLength={maxLength}
          aria-describedby={`${id}-count`}
          onChange={(event) => setLength(event.target.value.length)}
          className={`${input} min-h-20 side:min-h-20`}
        />
        <p id={`${id}-count`} className="mt-1 text-right text-xs text-ink2 tabular-nums">
          {length} / {maxLength}
        </p>
      </div>
    </div>
  );
}
