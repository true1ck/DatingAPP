"use client";

import { useActionState } from "react";
import { button, input } from "@/components/button";
import { ErrorNotice } from "@/components/notice";
import { SubmitButton } from "@/components/submit-button";
import { removeFactor, secondFactor, type MfaState } from "./actions";

function CodeInput({ id }: { id: string }) {
  return (
    <input
      id={id}
      name="code"
      inputMode="numeric"
      autoComplete="one-time-code"
      pattern="[0-9 ]{6,7}"
      maxLength={7}
      required
      className={input}
    />
  );
}

const codeLabel = "mb-1 block text-xs font-medium text-ink2";

/**
 * Takes the authenticator off the account, for someone with a new phone or one
 * who only tried it. The current code is asked for, so that a screen left open
 * is not enough.
 */
export function RemoveFactorForm({ factorId }: { factorId: string }) {
  const [state, action] = useActionState<MfaState, FormData>(removeFactor, {});
  return (
    <details open={state.error ? true : undefined} className="border-y border-hairline">
      <summary className="flex min-h-11 cursor-pointer items-center text-sm font-medium">
        Replace or remove your authenticator
      </summary>
      <form action={action} className="space-y-3 pt-1 pb-4">
        <input type="hidden" name="factor_id" value={factorId} />
        <p className="text-sm">
          This takes the current one off your account. To move to a new phone, set up the new one
          straight afterwards, on the next screen.
        </p>
        {state.error ? <ErrorNotice>{state.error}</ErrorNotice> : null}
        <div>
          <label htmlFor="remove-code" className={codeLabel}>
            Six-digit code from the current one
          </label>
          <CodeInput id="remove-code" />
        </div>
        <SubmitButton className={`${button.danger} w-full`}>Remove this authenticator</SubmitButton>
      </form>
    </details>
  );
}

/**
 * `factorId` is the authenticator already set up, if there is one. `optional`:
 * the tool opens without one.
 */
export function SecondFactorForm({ factorId, optional }: { factorId: string | null; optional: boolean }) {
  const [state, action] = useActionState<MfaState, FormData>(secondFactor, {});
  const id = factorId ?? state.enrol?.factorId;

  return (
    <div className="space-y-4">
      {state.error ? <ErrorNotice>{state.error}</ErrorNotice> : null}

      {!id ? (
        <form action={action} className="space-y-3">
          <input type="hidden" name="intent" value="enrol" />
          <p>
            {optional
              ? "A second step is optional here. With one, signing in also asks for a six-digit code from an authenticator app on your phone."
              : "Staff accounts need a second step: a six-digit code from an authenticator app on your phone. Set it up once."}
          </p>
          <SubmitButton className={`${button.primary} w-full`}>Set up an authenticator</SubmitButton>
        </form>
      ) : (
        <form action={action} className="space-y-3">
          <input type="hidden" name="intent" value="verify" />
          <input type="hidden" name="factor_id" value={id} />
          {state.enrol ? (
            <div className="space-y-3">
              <p>Scan this with your authenticator app, then type the code it shows.</p>
              {/* A data: image from the sign-in service. */}
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={state.enrol.qr} alt="QR code for your authenticator app" className="size-48" />
              <p className="text-xs text-ink2">
                Can&apos;t scan it? Enter this key by hand:{" "}
                <code className="break-all text-ink">{state.enrol.secret}</code>
              </p>
            </div>
          ) : (
            <p>Enter the code your authenticator app shows for Mila.</p>
          )}
          <div>
            <label htmlFor="code" className={codeLabel}>
              Six-digit code
            </label>
            <CodeInput id="code" />
          </div>
          <SubmitButton className={`${button.primary} w-full`}>Verify</SubmitButton>
        </form>
      )}
    </div>
  );
}
