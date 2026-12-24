"use client";

import { useId } from "react";
import type { InviteState } from "@/lib/admin/invite";
import { input } from "./button";
import { CopyButton } from "./copy-button";

/** What happened to a sign-in link: mailed, or shown here once to pass on. */
export function InviteResult({ invited }: { invited: InviteState["invited"] }) {
  const id = useId();
  return (
    <div aria-live="polite">
      {invited ? (
        invited.link ? (
          <div role="status" className="space-y-2 border-y border-t-ink border-b-hairline py-3 text-sm">
            <p className="font-medium">
              No email was sent. Give {invited.email} this link yourself.
            </p>
            <p>
              It is shown only now, works once and for one hour, and whoever opens it is signed in as
              them. Send it privately.
            </p>
            <label htmlFor={id} className="mb-1 block text-xs font-medium text-ink2">
              Sign-in link
            </label>
            <input
              id={id}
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
  );
}
