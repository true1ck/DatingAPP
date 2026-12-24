"use client";

import Link from "next/link";
import { startTransition, useActionState, type FormEvent, type ReactNode } from "react";
import type { InviteState } from "@/lib/admin/invite";
import { button, input } from "./button";
import { InviteResult } from "./invite-result";
import { SubmitButton } from "./submit-button";

const label = "mb-1 block text-xs font-medium text-ink2";

type Props = {
  action: (state: InviteState, data: FormData) => Promise<InviteState>;
  /** Fields beside the address: a role, or which partner. */
  children?: ReactNode;
};

/** Invites one address, and shows the sign-in link when it couldn't be mailed. */
export function InviteForm({ action, children }: Props) {
  const [state, send, pending] = useActionState<InviteState, FormData>(action, {});

  const submit = (event: FormEvent<HTMLFormElement>) => {
    // Sent this way, what was typed stays if it is turned down.
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    startTransition(() => send(data));
  };

  return (
    <div className="max-w-xl space-y-4">
      <form action={send} onSubmit={submit} aria-busy={pending || undefined} className="space-y-3">
        {state.error ? (
          <p role="alert" className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
            {state.error}
            {state.fix ? (
              <>
                {" "}
                <Link href={state.fix.href} className="underline">
                  {state.fix.label}
                </Link>
              </>
            ) : null}
          </p>
        ) : null}
        <div>
          <label htmlFor="email" className={label}>
            Work email
          </label>
          <input id="email" name="email" type="email" autoComplete="off" required className={input} />
        </div>
        {children}
        <SubmitButton className={button.primary}>Invite</SubmitButton>
      </form>

      <InviteResult invited={state.invited} />
    </div>
  );
}
