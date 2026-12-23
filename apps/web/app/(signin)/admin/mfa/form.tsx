"use client";

import { useActionState } from "react";
import { button, input } from "@/components/button";
import { ErrorNotice } from "@/components/notice";
import { SubmitButton } from "@/components/submit-button";
import { secondFactor, type MfaState } from "./actions";

/** `factorId` is the authenticator already set up, if there is one. */
export function SecondFactorForm({ factorId }: { factorId: string | null }) {
  const [state, action] = useActionState<MfaState, FormData>(secondFactor, {});
  const id = factorId ?? state.enrol?.factorId;

  return (
    <div className="space-y-4">
      {state.error ? <ErrorNotice>{state.error}</ErrorNotice> : null}

      {!id ? (
        <form action={action} className="space-y-3">
          <input type="hidden" name="intent" value="enrol" />
          <p>
            Staff accounts need a second step: a six-digit code from an authenticator app on your
            phone. Set it up once.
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
            <label htmlFor="code" className="mb-1 block text-xs font-medium text-ink2">
              Six-digit code
            </label>
            <input
              id="code"
              name="code"
              inputMode="numeric"
              autoComplete="one-time-code"
              pattern="[0-9 ]{6,7}"
              maxLength={7}
              required
              className={input}
            />
          </div>
          <SubmitButton className={`${button.primary} w-full`}>Verify</SubmitButton>
        </form>
      )}
    </div>
  );
}
