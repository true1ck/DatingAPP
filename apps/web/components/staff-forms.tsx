// Forms staff use in more than one place. Each says what it does before the
// reason is typed.

import type { ReactNode } from "react";
import { cancelDate, refundPayment } from "@/app/(admin)/admin/members/actions";
import { ActionForm, type FormState } from "@/components/action-form";
import { button, input } from "@/components/button";
import { SubmitButton } from "@/components/submit-button";
import { rupees } from "@/lib/format";

export const labelText = "mb-1 block text-xs font-medium text-ink2";

/** Hidden fields naming the page to come back to, and what is acted on. */
type Fields = Record<string, string>;

function Hidden({ fields }: { fields: Fields }) {
  return Object.entries(fields).map(([name, value]) => (
    <input key={name} type="hidden" name={name} value={value} />
  ));
}

/** A form with a required reason, folded behind its own line. */
export function ReasonForm({
  id,
  summary,
  effect,
  label = "Why",
  name = "note",
  maxLength = 500,
  confirm,
  danger,
  fields,
  action,
  children,
}: {
  /** Unique on the page: it names the inputs. */
  id: string;
  summary: string;
  effect: ReactNode;
  label?: string;
  name?: string;
  maxLength?: number;
  confirm: string;
  danger?: boolean;
  fields: Fields;
  action: (state: FormState, data: FormData) => Promise<FormState>;
  children?: ReactNode;
}) {
  return (
    <ActionForm action={action} summary={summary} danger={danger}>
      <Hidden fields={fields} />
      <p className="text-sm">{effect}</p>
      {children}
      <div>
        <label htmlFor={id} className={labelText}>
          {label}
        </label>
        <textarea
          id={id}
          name={name}
          required
          minLength={name === "note" ? 5 : 1}
          maxLength={maxLength}
          className={`${input} min-h-20 side:min-h-20`}
        />
      </div>
      <SubmitButton className={danger ? button.danger : button.primary}>{confirm}</SubmitButton>
    </ActionForm>
  );
}

export function CancelDateForm({ dateId, fields }: { dateId: string; fields: Fields }) {
  return (
    <ReasonForm
      id={`cancel-${dateId}`}
      summary="Cancel this date"
      effect="Both people are told the date is off and get back anything they paid. The café time is freed. It can't be undone."
      confirm="Cancel the date"
      maxLength={300}
      danger
      fields={{ ...fields, date_id: dateId }}
      action={cancelDate}
    />
  );
}

export function RefundForm({
  paymentId,
  paid,
  refundablePaise,
  fields,
}: {
  paymentId: string;
  paid: number;
  /** Left out where the page doesn't know what was already returned. */
  refundablePaise?: number;
  fields: Fields;
}) {
  const id = `refund-${paymentId}`;
  return (
    <ReasonForm
      id={`${id}-note`}
      summary="Refund this payment"
      effect={
        refundablePaise === undefined
          ? `They paid ${rupees(paid)}. You can't return more than what hasn't been returned already.`
          : `They paid ${rupees(paid)}; ${rupees(refundablePaise)} can still be returned.`
      }
      confirm="Refund"
      danger
      fields={{ ...fields, payment_id: paymentId }}
      action={refundPayment}
    >
      <div>
        <label htmlFor={id} className={labelText}>
          Amount in rupees
        </label>
        <input
          id={id}
          name="amount"
          inputMode="decimal"
          required
          defaultValue={(refundablePaise ?? paid) / 100}
          className={`${input} max-w-40`}
        />
      </div>
    </ReasonForm>
  );
}
