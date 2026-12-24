import Link from "next/link";
import {
  paymentStatusWords,
  problemWords,
  refundReasonWords,
  refundState,
  type Payment,
  type PaymentView,
} from "@/lib/admin/payments";
import { formatDateTime, rupees, words } from "@/lib/format";
import { Badge } from "./badge";
import { textLink } from "./button";
import { RefundForm } from "./staff-forms";

/** One payment with its refunds. Used by the list and by the search. */
export function PaymentItem({ payment, view }: { payment: Payment; view: PaymentView }) {
  const headingId = `payment-${payment.payment_id}`;
  const who = payment.user?.first_name || "Unnamed member";
  const troubled = payment.problem !== null || payment.refunds.some((r) => refundState(r).trouble);
  const references = [
    payment.receipt_number ? `Receipt ${payment.receipt_number}` : null,
    payment.razorpay_order_id,
    payment.razorpay_payment_id,
  ].filter(Boolean);

  return (
    <article aria-labelledby={headingId} className="border-b border-hairline py-4">
      <div className="flex flex-wrap items-center gap-2">
        <Badge tone={payment.status === "captured" ? "strong" : "quiet"}>
          {paymentStatusWords(payment.status)}
        </Badge>
        {troubled ? <Badge tone="urgent">Needs attention</Badge> : null}
      </div>
      <h2 id={headingId} className="mt-2 font-serif text-[26px] leading-tight">
        {rupees(payment.amount_paise)} from {who}
      </h2>
      <p className="text-sm">
        {words(payment.purpose)} · {formatDateTime(payment.created_at)}
        {payment.user ? (
          <>
            {" · "}
            <Link
              href={`/admin/members/${payment.user.id}`}
              className={textLink}
              aria-describedby={headingId}
            >
              Member page
            </Link>
          </>
        ) : null}
      </p>
      {references.length > 0 ? (
        <p className="text-xs break-all text-ink2">{references.join(" · ")}</p>
      ) : null}
      {payment.problem ? (
        <p className="mt-1 max-w-prose text-sm text-danger">{problemWords(payment.problem)}</p>
      ) : null}
      {payment.refunds.length > 0 ? (
        <ul className="mt-2 border-l border-hairline pl-3 text-sm" aria-label="Refunds">
          {payment.refunds.map((refund) => {
            const state = refundState(refund);
            return (
              <li key={refund.refund_id} className="py-1">
                <span className="tabular-nums">{rupees(refund.amount_paise)}</span> refund,{" "}
                {refundReasonWords(refund.reason)}, {formatDateTime(refund.created_at)}:{" "}
                <span className={state.trouble ? "font-medium text-danger" : ""}>{state.text}</span>
                {refund.note ? <span className="block break-words text-ink2">{refund.note}</span> : null}
              </li>
            );
          })}
        </ul>
      ) : null}
      {payment.refundable_paise > 0 ? (
        <div className="mt-2 max-w-xl [&>details]:border-b-0">
          <RefundForm
            // Comes back folded and filled with what is left after a refund.
            key={payment.refundable_paise}
            paymentId={payment.payment_id}
            paid={payment.amount_paise}
            refundablePaise={payment.refundable_paise}
            fields={{ back: "payments", show: view }}
          />
        </div>
      ) : null}
    </article>
  );
}
