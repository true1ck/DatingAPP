"use client";

import { startTransition, useActionState, useEffect, useRef, type FormEvent } from "react";
import { button, input } from "@/components/button";
import { SubmitButton } from "@/components/submit-button";
import { inputsFor, type Inputs, type Json, type Spec } from "@/lib/admin/config";

export type SettingState = {
  error?: string;
  /** The input to mark as wrong. */
  field?: string;
  /** What was typed, so it is still there when the page comes back without scripts. */
  typed?: Inputs;
  /**
   * Old and new, to read before saving. `value` is the new value as JSON, and
   * `warning` what a risky one will do.
   */
  preview?: { before: string; after: string; value: string; warning?: string | null };
};

const label = "mb-1 block text-xs font-medium text-ink2";
const tick = "flex min-h-11 items-center gap-2 text-sm";
const box = "size-5 shrink-0";

const genders = [
  ["woman", "Women"],
  ["man", "Men"],
  ["nonbinary", "Nonbinary members"],
] as const;

function Fields({ spec, values, wrong }: { spec: Spec; values: Inputs; wrong?: string }) {
  const one = (name: string) => values[name]?.[0] ?? "";
  const mark = (name: string) => ({ "aria-invalid": wrong === name ? true : undefined });
  const single = (type: string, extra: object = {}, text = "New value") => (
    <div>
      <label htmlFor="value" className={label}>
        {text}
      </label>
      <input
        id="value"
        name="value"
        type={type}
        defaultValue={one("value")}
        className={`${input} max-w-md`}
        {...mark("value")}
        {...extra}
      />
    </div>
  );
  const select = (options: { value: string; label: string }[]) => (
    <div>
      <label htmlFor="value" className={label}>
        New value
      </label>
      <select
        id="value"
        name="value"
        defaultValue={one("value")}
        className={`${input} max-w-md`}
        {...mark("value")}
      >
        {options.map((o) => (
          <option key={o.value} value={o.value}>
            {o.label}
          </option>
        ))}
      </select>
    </div>
  );
  const area = (rows: number, text: string) => (
    <div>
      <label htmlFor="value" className={label}>
        {text}
      </label>
      <textarea
        id="value"
        name="value"
        rows={rows}
        defaultValue={one("value")}
        className={input}
        {...mark("value")}
      />
    </div>
  );

  switch (spec.kind) {
    case "bool":
      return select([
        { value: "true", label: "On" },
        { value: "false", label: "Off" },
      ]);
    case "choice":
      return select(spec.options);
    case "int":
      return single("number", { min: spec.min, max: spec.max, step: 1, inputMode: "numeric" });
    case "number":
      return single("number", { min: spec.min, max: spec.max, step: "any", inputMode: "decimal" });
    case "money":
      return single("text", { inputMode: "decimal" }, "New price in rupees");
    case "text":
      return spec.input === "textarea"
        ? area(4, "New value")
        : // A plain text box for addresses, so the database's rule is the only rule.
          single(spec.input === "time" ? "time" : spec.input === "tel" ? "tel" : "text");
    case "window":
      return (
        <div className="flex flex-wrap gap-3">
          {(["from", "to"] as const).map((name) => (
            <div key={name}>
              <label htmlFor={name} className={label}>
                {name === "from" ? "Calls start" : "Calls end"}
              </label>
              <input
                id={name}
                name={name}
                type="time"
                required
                defaultValue={one(name)}
                className={input}
                {...mark(name)}
              />
            </div>
          ))}
        </div>
      );
    case "group":
      return (
        <div className="grid gap-3 wide:grid-cols-2">
          {spec.parts.map((part) => (
            <div key={part.name}>
              <label htmlFor={part.name} className={label}>
                {part.label}
              </label>
              <input
                id={part.name}
                name={part.name}
                type="text"
                inputMode={
                  part.type === "int" ? "numeric" : part.type === "number" ? "decimal" : undefined
                }
                defaultValue={one(part.name)}
                className={input}
                {...mark(part.name)}
              />
            </div>
          ))}
        </div>
      );
    case "genders":
      return (
        <fieldset>
          <legend className={label}>Who never pays</legend>
          {genders.map(([value, text]) => (
            <label key={value} className={tick}>
              <input
                type="checkbox"
                name="value"
                value={value}
                defaultChecked={values.value?.includes(value)}
                className={box}
              />
              {text}
            </label>
          ))}
        </fieldset>
      );
    case "words":
      return area(8, "Words, one to a line");
    case "json":
      return area(8, "New value, as JSON");
    case "fixed":
      return null;
  }
}

/**
 * Changes one setting in two steps: the first press shows the old and new value,
 * the second saves what was shown.
 */
export function SettingForm({
  settingKey,
  spec,
  current,
  action,
}: {
  settingKey: string;
  spec: Spec;
  current: Json;
  action: (state: SettingState, data: FormData) => Promise<SettingState>;
}) {
  const [state, send, pending] = useActionState(action, {});
  const answer = useRef<HTMLDivElement>(null);
  const values = state.typed ?? inputsFor(spec, current);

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

  return (
    <form action={send} onSubmit={submit} aria-busy={pending || undefined} noValidate>
      <input type="hidden" name="key" value={settingKey} />
      <fieldset disabled={pending} className="min-w-0 space-y-4">
        <Fields spec={spec} values={values} wrong={state.field} />
        {spec.kind === "text" || spec.kind === "group" ? (
          <p className="text-sm text-ink2">{spec.hint}</p>
        ) : null}
        {/* First in the form, so that pressing Enter reviews and never saves. */}
        <SubmitButton className={state.preview ? button.quiet : button.primary}>
          Review the change
        </SubmitButton>
        <div ref={answer} tabIndex={-1}>
          {state.error ? (
            <p role="alert" className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
              {state.error}
            </p>
          ) : null}
          {state.preview ? (
            <div role="status" className="border-y border-t-ink border-b-hairline py-3 text-sm">
              <dl className="space-y-2">
                <div>
                  <dt className="text-xs text-ink2">Now</dt>
                  <dd className="break-words">{state.preview.before}</dd>
                </div>
                <div>
                  <dt className="text-xs text-ink2">After saving</dt>
                  <dd className="font-medium break-words">{state.preview.after}</dd>
                </div>
              </dl>
              {state.preview.warning ? (
                <p className="mt-3 border-l-2 border-danger pl-3 font-medium text-danger">
                  {state.preview.warning}
                </p>
              ) : null}
              <input type="hidden" name="previewed" value={state.preview.value} />
              <SubmitButton name="confirm" value="yes" className={`${button.primary} mt-3`}>
                Save this change
              </SubmitButton>
            </div>
          ) : null}
        </div>
      </fieldset>
    </form>
  );
}
