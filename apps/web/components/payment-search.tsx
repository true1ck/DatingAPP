"use client";

import { startTransition, useActionState, useState, type FormEvent, type ReactNode } from "react";
import { searchPayments, type PaymentSearchState } from "@/app/(admin)/admin/payments/actions";
import { PAYMENT_LIMIT } from "@/lib/admin/payments";
import { button, input } from "./button";
import { PaymentItem } from "./payment-item";
import { SubmitButton } from "./submit-button";

/**
 * Finds a payment. What is typed may be a phone number, so it is posted. The
 * full list (`children`) makes way for what was found, so the two never read as
 * one.
 */
export function PaymentSearch({ children }: { children: ReactNode }) {
  const [round, setRound] = useState(0);
  return (
    <Search key={round} clear={() => setRound(round + 1)}>
      {children}
    </Search>
  );
}

function Search({ clear, children }: { clear: () => void; children: ReactNode }) {
  const [state, send, pending] = useActionState<PaymentSearchState, FormData>(searchPayments, {});

  const submit = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    startTransition(() => send(data));
  };

  return (
    <div className="space-y-4">
      <form action={send} onSubmit={submit} role="search" className="max-w-xl">
        <label htmlFor="payment-q" className="mb-1 block text-xs font-medium text-ink2">
          Find a payment
        </label>
        <div className="flex gap-2">
          <input id="payment-q" name="q" type="search" minLength={2} required autoComplete="off" className={input} />
          <SubmitButton className={button.primary}>Search</SubmitButton>
        </div>
        <p className="mt-1 text-xs text-ink2">
          A whole phone number, the start of a first name, a receipt number, or an order or payment
          id. Searches are recorded, without what was typed.
        </p>
      </form>

      {state.error ? (
        <p role="alert" className="text-sm text-danger">
          {state.error}
        </p>
      ) : null}

      <div aria-live="polite" aria-busy={pending || undefined}>
        {state.found ? (
          <section aria-label="Found payments" className="space-y-2">
            <div className="flex flex-wrap items-center gap-3">
              <p className="text-sm">
                {state.found.length === 0
                  ? "No payment matches."
                  : `${state.found.length >= PAYMENT_LIMIT ? "The newest " : ""}${state.found.length} found.`}
              </p>
              <button type="button" className={button.quiet} onClick={clear}>
                Show all payments
              </button>
            </div>
            {state.found.length > 0 ? (
              <div className="border-t border-ink">
                {state.found.map((payment) => (
                  <PaymentItem key={payment.payment_id} payment={payment} view="all" />
                ))}
              </div>
            ) : null}
          </section>
        ) : null}
      </div>

      {state.found ? null : children}
    </div>
  );
}
