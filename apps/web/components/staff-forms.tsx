// Forms staff use in more than one place. Each says what it does before the
// reason is typed.

import type { ReactNode } from "react";
import { cancelDate, closeUnderage, refundPayment } from "@/app/(admin)/admin/members/actions";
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

/** What the identity call does about someone under age, for an account already checked. */
export function CloseUnderageForm({
  userId,
  reportId,
  minAge,
  today,
}: {
  userId: string;
  reportId?: string;
  minAge: number;
  /** As the date input writes it. */
  today: string;
}) {
  return (
    <ReasonForm
      id="underage-note"
      summary="Close the account as under age"
      effect={`For someone under ${minAge}. Dates to come are cancelled and both people refunded, they are signed out and texted, their number is refused for 90 days, and the account, with its photos, answers and messages, is erased within minutes, or, while a safety case about them or one of their dates is open, once that is closed; while a date of theirs is under way, only after it. Messages already kept with a report stay. It can't be undone.`}
      label="How you know (only staff see it; no ID numbers)"
      confirm="Close as under age"
      danger
      fields={{ user_id: userId, ...(reportId ? { report_id: reportId } : {}) }}
      action={closeUnderage}
    >
      <div>
        <label htmlFor="underage-dob" className={labelText}>
          Their date of birth, if you have seen it on an ID
        </label>
        <input id="underage-dob" name="dob" type="date" max={today} className={`${input} max-w-60`} />
      </div>
      <label className="flex min-h-11 items-center gap-3 text-sm side:min-h-9">
        <input type="checkbox" name="confirm" value="yes" required className="size-5 shrink-0 accent-ink" />
        I have checked: they are under {minAge}
      </label>
    </ReasonForm>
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
  refundablePaise: number;
  fields: Fields;
}) {
  const id = `refund-${paymentId}`;
  return (
    <ReasonForm
      id={`${id}-note`}
      summary="Refund this payment"
      effect={`They paid ${rupees(paid)}; ${rupees(refundablePaise)} can still be returned.`}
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
          defaultValue={refundablePaise / 100}
          className={`${input} max-w-40`}
        />
      </div>
    </ReasonForm>
  );
}
