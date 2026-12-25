"use client";

import Link from "next/link";
import {
  startTransition,
  useActionState,
  useEffect,
  useRef,
  type FormEvent,
  type ReactNode,
} from "react";
import { button } from "./button";
import { SubmitButton } from "./submit-button";
import { Summary } from "./summary";

/** What a form's action answers when it couldn't do what was asked. */
export type FormState = {
  error?: string;
  /** One line per thing to put right. */
  problems?: string[];
  /** Names of the inputs to mark as wrong. */
  fields?: string[];
  /** Where to go to put it right, when that is another page. */
  link?: { href: string; label: string };
  /** It worked: said above the form, which is then emptied. */
  done?: string;
  /** With [error] as the warning: a button that sends the form again, having read it. */
  confirm?: { name: string; label: string };
};

type Props = {
  action: (state: FormState, data: FormData) => Promise<FormState>;
  children: ReactNode;
  className?: string;
  /**
   * Folds the form behind this line, so that a serious action takes a second,
   * deliberate press. It stays open while there is an error to read.
   */
  summary?: string;
  danger?: boolean;
};

/**
 * A form that keeps what was typed when it is turned down. The answer shows
 * above it. Without scripts it posts as any form does.
 */
export function ActionForm({ action, children, className, summary, danger }: Props) {
  const [state, send, pending] = useActionState(action, {});
  const form = useRef<HTMLFormElement>(null);
  const alert = useRef<HTMLDivElement>(null);

  useEffect(() => {
    for (const input of form.current?.querySelectorAll("[aria-invalid]") ?? []) {
      input.removeAttribute("aria-invalid");
    }
    for (const name of state.fields ?? []) {
      form.current?.querySelector(`[name="${name}"]`)?.setAttribute("aria-invalid", "true");
    }
    if (state.error) {
      // What was typed has not been saved after all.
      form.current?.dispatchEvent(new CustomEvent("mila:refused", { bubbles: true }));
      alert.current?.focus();
    }
    if (state.done) form.current?.reset();
  }, [state]);

  const submit = (event: FormEvent<HTMLFormElement>) => {
    // Sent this way, React doesn't empty the form afterwards.
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    // Which button was pressed, as a plain post would say.
    const pressed = (event.nativeEvent as SubmitEvent).submitter as HTMLButtonElement | null;
    if (pressed?.name) data.append(pressed.name, pressed.value);
    startTransition(() => send(data));
  };

  const body = (
    <form
      ref={form}
      action={send}
      onSubmit={submit}
      aria-busy={pending || undefined}
      className={className}
    >
      {state.done ? (
        <p role="status" className="mb-4 border-y border-t-ink border-b-hairline py-3 text-sm">
          {state.done}
        </p>
      ) : null}
      {state.error ? (
        <div
          ref={alert}
          tabIndex={-1}
          role="alert"
          className="mb-4 border-y border-t-danger border-b-hairline py-3 text-sm text-danger"
        >
          <p>{state.error}</p>
          {state.link ? (
            <p>
              <Link href={state.link.href} className="underline">
                {state.link.label}
              </Link>
            </p>
          ) : null}
          {state.problems?.length ? (
            <ul className="mt-1 list-disc pl-5">
              {state.problems.map((problem) => (
                <li key={problem}>{problem}</li>
              ))}
            </ul>
          ) : null}
        </div>
      ) : null}
      <fieldset disabled={pending} className="min-w-0 space-y-4">
        {children}
        {/* After the form's own button, so that pressing Enter never confirms. */}
        {state.confirm ? (
          <div>
            <SubmitButton name={state.confirm.name} value="yes" className={button.danger}>
              {state.confirm.label}
            </SubmitButton>
          </div>
        ) : null}
      </fieldset>
    </form>
  );
  if (!summary) return body;
  return (
    <details open={state.error ? true : undefined} className="group border-b border-hairline">
      <Summary className={danger ? "text-danger" : ""}>{summary}</Summary>
      <div className="max-w-xl pt-1 pb-4">{body}</div>
    </details>
  );
}
