"use client";

import { useEffect, useId, useRef, useState, type TextareaHTMLAttributes } from "react";
import { input } from "./button";

type Props = Omit<TextareaHTMLAttributes<HTMLTextAreaElement>, "defaultValue" | "maxLength"> & {
  label: string;
  maxLength: number;
  defaultValue?: string;
  /** Ask before leaving the page with an edit that wasn't sent. */
  warnUnsaved?: boolean;
};

/** A labelled text box with a character count. */
export function NoteField({ label, maxLength, defaultValue = "", warnUnsaved, ...props }: Props) {
  const [length, setLength] = useState(defaultValue.length);
  const box = useRef<HTMLTextAreaElement>(null);
  const id = useId();

  useEffect(() => {
    const field = box.current;
    if (!warnUnsaved || !field) return;
    let sent = false;
    const unsaved = () => !sent && field.value !== field.defaultValue;
    const onSubmit = () => (sent = true);
    const onInput = () => (sent = false);
    const onUnload = (event: BeforeUnloadEvent) => {
      if (unsaved()) event.preventDefault();
    };
    // Moving around inside the app doesn't unload the page, so catch links too.
    const onClick = (event: MouseEvent) => {
      const link = (event.target as Element).closest?.("a[href]");
      if (link && unsaved() && !window.confirm("Leave without saving your note?")) {
        event.preventDefault();
        event.stopPropagation();
      }
    };
    const form = field.form;
    form?.addEventListener("submit", onSubmit);
    // A save that was turned down leaves the edit unsaved.
    form?.addEventListener("mila:refused", onInput);
    field.addEventListener("input", onInput);
    window.addEventListener("beforeunload", onUnload);
    document.addEventListener("click", onClick, true);
    return () => {
      form?.removeEventListener("submit", onSubmit);
      form?.removeEventListener("mila:refused", onInput);
      field.removeEventListener("input", onInput);
      window.removeEventListener("beforeunload", onUnload);
      document.removeEventListener("click", onClick, true);
    };
  }, [warnUnsaved]);

  return (
    <div>
      <label htmlFor={id} className="mb-1 block text-xs font-medium text-ink2">
        {label}
      </label>
      <textarea
        {...props}
        id={id}
        ref={box}
        maxLength={maxLength}
        defaultValue={defaultValue}
        aria-describedby={`${id}-count`}
        onChange={(event) => setLength(event.target.value.length)}
        className={`${input} min-h-20 side:min-h-20 read-only:bg-soft`}
      />
      <p id={`${id}-count`} className="mt-1 text-right text-xs text-ink2 tabular-nums">
        {length} / {maxLength}
      </p>
    </div>
  );
}
