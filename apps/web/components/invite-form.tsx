"use client";

import { startTransition, useActionState, type FormEvent } from "react";
import { inviteStaff, type InviteState } from "@/app/(admin)/admin/staff/actions";
import { staffRoles } from "@/lib/admin/staff";
import { button, input } from "./button";
import { CopyButton } from "./copy-button";
import { SubmitButton } from "./submit-button";

const label = "mb-1 block text-xs font-medium text-ink2";

export function InviteForm() {
  const [state, send, pending] = useActionState<InviteState, FormData>(inviteStaff, {});

  const submit = (event: FormEvent<HTMLFormElement>) => {
    // Sent this way, what was typed stays if it is turned down.
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    startTransition(() => send(data));
  };

  const invited = state.invited;
  return (
    <div className="max-w-xl space-y-4">
      <form action={send} onSubmit={submit} aria-busy={pending || undefined} className="space-y-3">
        {state.error ? (
          <p role="alert" className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
            {state.error}
          </p>
        ) : null}
        <div>
          <label htmlFor="email" className={label}>
            Work email
          </label>
          <input id="email" name="email" type="email" autoComplete="off" required className={input} />
        </div>
        <div>
          <label htmlFor="role" className={label}>
            Role
          </label>
          <select id="role" name="role" required defaultValue="" className={input}>
            <option value="" disabled>
              Choose a role
            </option>
            {staffRoles.map((r) => (
              <option key={r.role} value={r.role}>
                {r.label}: {r.can}
              </option>
            ))}
          </select>
        </div>
        <SubmitButton className={button.primary}>Invite</SubmitButton>
      </form>

      <div aria-live="polite">
        {invited ? (
          invited.link ? (
            <div role="status" className="space-y-2 border-y border-t-ink border-b-hairline py-3 text-sm">
              <p className="font-medium">
                No email was sent. Give {invited.email} this link yourself.
              </p>
              <p>
                It is shown only now, works once and for one hour, and whoever opens it is signed in
                as them. Send it privately.
              </p>
              <label htmlFor="invite-link" className={label}>
                Sign-in link
              </label>
              <input
                id="invite-link"
                readOnly
                value={invited.link}
                onFocus={(event) => event.currentTarget.select()}
                className={input}
              />
              <CopyButton key={invited.link} text={invited.link} label="Copy link" />
            </div>
          ) : (
            <p role="status" className="border-y border-t-ink border-b-hairline py-3 text-sm">
              We emailed {invited.email} a sign-in link. It works for one hour.
            </p>
          )
        ) : null}
      </div>
    </div>
  );
}
