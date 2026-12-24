"use client";

import { startTransition, useActionState, type FormEvent } from "react";
import type { InviteState } from "@/lib/admin/invite";
import { button } from "./button";
import { InviteResult } from "./invite-result";
import { SubmitButton } from "./submit-button";

/** A fresh sign-in link for someone who already has access. */
export function ResendLink({
  action,
  email,
  fields,
}: {
  action: (state: InviteState, data: FormData) => Promise<InviteState>;
  email: string;
  fields: Record<string, string>;
}) {
  const [state, send] = useActionState<InviteState, FormData>(action, {});

  const submit = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    startTransition(() => send(data));
  };

  return (
    <div className="space-y-2">
      <form action={send} onSubmit={submit}>
        {Object.entries(fields).map(([name, value]) => (
          <input key={name} type="hidden" name={name} value={value} />
        ))}
        <SubmitButton className={button.quiet}>
          Send a new sign-in link<span className="sr-only"> to {email}</span>
        </SubmitButton>
      </form>
      {state.error ? (
        <p role="alert" className="text-sm text-danger">
          {state.error}
        </p>
      ) : null}
      <InviteResult invited={state.invited} />
    </div>
  );
}
