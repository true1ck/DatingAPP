"use client";

import { startTransition, useActionState, useEffect, useRef, useState, type FormEvent } from "react";
import { button, input } from "@/components/button";
import { SubmitButton } from "@/components/submit-button";

export type BreachState = {
  error?: string;
  /** Names of the inputs to mark as wrong. */
  fields?: string[];
  /** What it would reach, to read before sending. */
  preview?: { lines: string[]; warnings: string[]; text: string; seen: string; members: number };
};

const label = "mb-1 block text-xs font-medium text-ink2";

/**
 * Sends in two presses: the first says whom the message reaches and how it
 * reads, the second sends exactly that.
 */
export function BreachForm({
  action,
}: {
  action: (state: BreachState, data: FormData) => Promise<BreachState>;
}) {
  const [state, send, pending] = useActionState(action, {});
  const [audience, setAudience] = useState("everyone");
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
    <form action={send} onSubmit={submit} aria-busy={pending || undefined} className="max-w-xl">
      <fieldset disabled={pending} className="min-w-0 space-y-4">
        <div>
          <label htmlFor="subject" className={label}>
            Title, shown on the lock screen and as the email&apos;s subject
          </label>
          <input
            id="subject"
            name="subject"
            required
            minLength={5}
            maxLength={80}
            defaultValue="About your data"
            className={input}
            aria-invalid={wrong("subject")}
          />
        </div>
        <div>
          <label htmlFor="message" className={label}>
            What happened and when; what it may mean for them; what you are doing; what they can do
          </label>
          <textarea
            id="message"
            name="message"
            required
            minLength={40}
            maxLength={1500}
            rows={10}
            className={input}
            aria-invalid={wrong("message")}
          />
        </div>
        <fieldset>
          <legend className={label}>Who it is for</legend>
          {(
            [
              ["everyone", "Every member, closed and banned accounts included"],
              ["list", "Only the members in a list"],
            ] as const
          ).map(([value, text]) => (
            <label key={value} className="flex min-h-11 items-center gap-2 text-sm side:min-h-9">
              <input
                type="radio"
                name="audience"
                value={value}
                checked={audience === value}
                onChange={() => setAudience(value)}
                className="size-5 shrink-0 accent-ink"
              />
              {text}
            </label>
          ))}
        </fieldset>
        {audience === "list" ? (
          <div>
            <label htmlFor="people" className={label}>
              Phone numbers, email addresses or account ids, one to a line
            </label>
            <textarea id="people" name="people" rows={6} className={input} aria-invalid={wrong("people")} />
          </div>
        ) : null}
        {/* First in the form, so that pressing Enter looks and never sends. */}
        <SubmitButton className={state.preview ? button.quiet : button.primary}>
          See who it reaches
        </SubmitButton>
        <div ref={answer} tabIndex={-1}>
          {state.error ? (
            <p role="alert" className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
              {state.error}
            </p>
          ) : null}
          {state.preview ? (
            <div role="status" className="space-y-2 border-y border-t-ink border-b-hairline py-3 text-sm">
              {state.preview.lines.map((line) => (
                <p key={line}>{line}</p>
              ))}
              {state.preview.warnings.map((warning) => (
                <p key={warning} className="border-l-2 border-danger pl-3 font-medium break-words text-danger">
                  {warning}
                </p>
              ))}
              <p className="text-xs text-ink2">As members will read it:</p>
              <p className="border-l border-hairline pl-3 break-words whitespace-pre-wrap">{state.preview.text}</p>
              <p className="font-medium">It can&apos;t be taken back.</p>
              <input type="hidden" name="seen" value={state.preview.seen} />
              <SubmitButton name="confirm" value="yes" className={button.danger}>
                Send to {state.preview.members.toLocaleString("en-IN")} now
              </SubmitButton>
            </div>
          ) : null}
        </div>
      </fieldset>
    </form>
  );
}
