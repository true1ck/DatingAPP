import { refundReasonWords, refundState, type Refund } from "@/lib/admin/payments";
import { formatDateTime, rupees } from "@/lib/format";

/** Every refund made on a payment, and where each has got to. */
export function RefundList({ refunds }: { refunds: Refund[] }) {
  if (refunds.length === 0) return null;
  return (
    <ul className="mt-2 border-l border-hairline pl-3 text-sm" aria-label="Refunds">
      {refunds.map((refund) => {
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
  );
}
