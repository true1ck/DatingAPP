/**
 * Date pass payments (`admin_payments`, `admin_refund`,
 * supabase/migrations/0024_payments.sql).
 */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";

export type Refund = {
  refund_id: string;
  amount_paise: number;
  reason: string;
  status: string;
  note: string | null;
  created_at: string;
};

export type Payment = {
  payment_id: string;
  user: { id: string; first_name: string | null } | null;
  date_id: string | null;
  purpose: string;
  amount_paise: number;
  status: string;
  receipt_number: string | null;
  /** Something a person has to sort out, such as `amount_mismatch`. */
  problem: string | null;
  razorpay_order_id: string | null;
  razorpay_payment_id: string | null;
  created_at: string;
  /** What can still be returned. */
  refundable_paise: number;
  refunds: Refund[];
};

/** The server sends this many at most. */
export const PAYMENT_LIMIT = 200;

/** `key` is the status asked of the server; "all" asks for none. */
export const paymentViews = [
  { key: "all", label: "All" },
  { key: "problem", label: "Needs attention" },
  { key: "captured", label: "Paid" },
  { key: "partially_refunded", label: "Partly refunded" },
  { key: "refunded", label: "Refunded" },
  { key: "created", label: "Waiting to be paid" },
  { key: "failed", label: "Not paid" },
] as const;

export type PaymentView = (typeof paymentViews)[number]["key"];

export function paymentView(value: unknown): PaymentView {
  return paymentViews.find((v) => v.key === value)?.key ?? "all";
}

export function paymentsPath(view: PaymentView): string {
  return view === "all" ? "/admin/payments" : `/admin/payments?show=${view}`;
}

const known = (table: Record<string, string>, key: string) =>
  Object.hasOwn(table, key) ? table[key]! : words(key);

export function paymentStatusWords(status: string): string {
  return known(
    {
      created: "Waiting to be paid",
      authorized: "Authorised, not yet taken",
      captured: "Paid",
      failed: "Not paid",
      refunded: "Refunded",
      partially_refunded: "Partly refunded",
    },
    status,
  );
}

/**
 * How a payment stands once every refund that has been made counts, not only the
 * ones the provider has confirmed.
 */
export function paymentStateWords(
  payment: Pick<Payment, "status" | "amount_paise" | "refunds">,
): string {
  const made = payment.refunds.filter((r) => r.status !== "failed");
  if (made.length === 0 || !["captured", "partially_refunded"].includes(payment.status)) {
    return paymentStatusWords(payment.status);
  }
  const all = made.reduce((sum, r) => sum + r.amount_paise, 0) >= payment.amount_paise;
  if (made.some((r) => r.status !== "processed")) {
    return all ? "Refund on its way" : "Part refund on its way";
  }
  return all ? "Refunded" : "Partly refunded";
}

export function refundReasonWords(reason: string): string {
  return known(
    {
      cancelled_in_time: "cancelled in time",
      cancelled_by_other: "the other person cancelled",
      venue_cancelled: "the café cancelled",
      safety: "safety",
      no_show: "no-show dispute",
      support: "by staff",
      late_payment: "paid too late",
      duplicate_payment: "paid twice",
    },
    reason,
  );
}

const DAY = 86_400_000;

export function refundState(
  refund: Pick<Refund, "status" | "created_at">,
  now: Date = new Date(),
): { text: string; trouble: boolean } {
  if (refund.status === "processed") return { text: "Returned", trouble: false };
  if (refund.status === "failed") return { text: "Didn't go through", trouble: true };
  return now.getTime() - new Date(refund.created_at).getTime() > DAY
    ? { text: "Still not through after a day", trouble: true }
    : { text: "On its way", trouble: false };
}

export function problemWords(problem: string): string {
  return problem === "amount_mismatch"
    ? "What was paid doesn't match the order, so no date was booked. Check it in Razorpay and return it there."
    : `Needs a person: ${words(problem)}.`;
}

const messages: ErrorTable = {
  invalid_status: "Choose one of the lists above.",
  too_short: "Type at least 2 characters.",
};

export function paymentsError(code: unknown): string | null {
  return errorText(messages, code);
}
