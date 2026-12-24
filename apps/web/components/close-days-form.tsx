"use client";

import { startTransition, useActionState, useEffect, useRef, type FormEvent } from "react";
import { button, input } from "@/components/button";
import { SubmitButton } from "@/components/submit-button";

export type CloseState = {
  error?: string;
  /** Names of the inputs to mark as wrong. */
  fields?: string[];
  /** What the chosen days hold, to read before closing them. */
  preview?: { lines: string[]; seen: string };
};

const label = "mb-1 block text-xs font-medium text-ink2";

/**
 * Closes days in two presses: the first says what those days hold, the second
 * closes exactly what was shown. Anything booked since is shown first.
 */
export function CloseDaysForm({
  today,
  action,
}: {
  today: string;
  action: (state: CloseState, data: FormData) => Promise<CloseState>;
}) {
  const [state, send, pending] = useActionState(action, {});
  const answer = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (state.error || state.preview) answer.current?.focus();
  }, [state]);

  const submit = (event: FormEvent<HTMLFormElement>) => {
    // Sent this way, React doesn't empty the form afterwards.
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const pressed = (event.nativeEvent as SubmitEvent).submitter as HTMLButtonElement | null;
    if (pressed?.name) data.append(pressed.name, pressed.value);
    startTransition(() => send(data));
  };
  const wrong = (name: string) => (state.fields?.includes(name) ? true : undefined);

  return (
    <details open={state.error || state.preview ? true : undefined} className="border-b border-hairline">
      <summary className="flex min-h-11 cursor-pointer items-center text-sm font-medium side:min-h-9">
        Close a day or more
      </summary>
      <form action={send} onSubmit={submit} aria-busy={pending || undefined} className="max-w-xl pt-1 pb-4">
        <fieldset disabled={pending} className="min-w-0 space-y-3">
          <p className="text-sm">
            Every time on those days is taken off. Anyone on one is told, refunded what they paid and
            offered other times. You see what that comes to before anything is done.
          </p>
          <div className="flex flex-wrap gap-3">
            <div>
              <label htmlFor="first-day" className={label}>
                First day closed
              </label>
              <input id="first-day" name="first_day" type="date" required min={today} className={input} aria-invalid={wrong("first_day")} />
            </div>
            <div>
              <label htmlFor="last-day" className={label}>
                Last day closed (leave empty for one day)
              </label>
              <input id="last-day" name="last_day" type="date" min={today} className={input} aria-invalid={wrong("last_day")} />
            </div>
          </div>
          <div>
            <label htmlFor="close-reason" className={label}>
              Why (only Mila&apos;s staff read this)
            </label>
            <textarea
              id="close-reason"
              name="reason"
              required
              minLength={5}
              maxLength={500}
              rows={2}
              className={input}
              aria-invalid={wrong("reason")}
            />
          </div>
          {/* First in the form, so that pressing Enter looks and never closes. */}
          <SubmitButton className={state.preview ? button.quiet : button.primary}>
            See what these days hold
          </SubmitButton>
          <div ref={answer} tabIndex={-1}>
            {state.error ? (
              <p role="alert" className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
                {state.error}
              </p>
            ) : null}
            {state.preview ? (
              <div role="status" className="space-y-1 border-y border-t-ink border-b-hairline py-3 text-sm">
                {state.preview.lines.map((line) => (
                  <p key={line}>{line}</p>
                ))}
                <input type="hidden" name="seen" value={state.preview.seen} />
                <SubmitButton name="confirm" value="yes" className={`${button.danger} mt-3`}>
                  Close these days
                </SubmitButton>
              </div>
            ) : null}
          </div>
        </fieldset>
      </form>
    </details>
  );
}
