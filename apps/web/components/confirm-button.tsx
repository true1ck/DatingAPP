"use client";

import { useId, useRef, type ReactNode } from "react";
import { button } from "./button";
import { SubmitButton } from "./submit-button";

type Props = {
  /** The page that asks the same question, for when scripts don't run. */
  href: string;
  label: string;
  title: string;
  confirmLabel: string;
  action: (data: FormData) => Promise<void>;
  /** The form's hidden fields and any explanation. */
  children: ReactNode;
  className?: string;
};

/** Asks before doing something that can't be undone. */
export function ConfirmButton({ href, label, title, confirmLabel, action, children, className }: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const heading = useId();
  return (
    <>
      <a
        href={href}
        className={className ?? button.quiet}
        onClick={(event) => {
          event.preventDefault();
          dialog.current?.showModal();
        }}
      >
        {label}
      </a>
      <dialog
        ref={dialog}
        aria-labelledby={heading}
        className="m-auto w-[min(28rem,calc(100vw-2rem))] rounded-button border border-hairline bg-paper p-6 text-ink"
      >
        <h2 id={heading} className="font-serif text-[28px] leading-tight">
          {title}
        </h2>
        <form action={action} onSubmit={() => dialog.current?.close()} className="mt-3 space-y-4">
          {children}
          <div className="flex flex-wrap justify-end gap-2">
            <button type="button" className={button.quiet} onClick={() => dialog.current?.close()}>
              Cancel
            </button>
            <SubmitButton className={button.primary}>{confirmLabel}</SubmitButton>
          </div>
        </form>
      </dialog>
    </>
  );
}
