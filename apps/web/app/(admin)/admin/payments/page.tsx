import type { Metadata } from "next";
import Link from "next/link";
import { Badge } from "@/components/badge";
import { button, textLink } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { RefundForm } from "@/components/staff-forms";
import { memberNotice } from "@/lib/admin/members";
import {
  PAYMENT_LIMIT,
  paymentStatusWords,
  paymentsError,
  paymentsPath,
  paymentView,
  paymentViews,
  problemWords,
  refundReasonWords,
  refundState,
  type Payment,
  type PaymentView,
} from "@/lib/admin/payments";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, rupees, words } from "@/lib/format";
import { moneyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Payments" };

function Item({ payment, view }: { payment: Payment; view: PaymentView }) {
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

export default async function PaymentsPage({ searchParams }: PageProps<"/admin/payments">) {
  await requireStaff(moneyRoles);
  const params = await searchParams;
  const view = paymentView(params.show);
  const supabase = await createClient();
  const [listed, config] = await Promise.all([
    supabase.rpc("admin_payments", view === "all" ? {} : { status: view }),
    supabase.rpc("get_public_config"),
  ]);
  if (listed.error) return <ErrorNotice>{paymentsError(rpcCode(listed.error))}</ErrorNotice>;
  if (config.error) throw new Error(`get_public_config failed: ${config.error.code}`);
  const payments = listed.data as unknown as Payment[];
  const passOn = (config.data as { date_pass: { enabled: boolean } }).date_pass.enabled;
  const notice = memberNotice(params.done);

  return (
    <div className="space-y-5">
      <PageHead
        context={
          payments.length >= PAYMENT_LIMIT
            ? `The newest ${PAYMENT_LIMIT}; older ones are in Razorpay`
            : "Date passes, newest first"
        }
        title="Payments"
      />
      {notice ? <Notice>{notice}</Notice> : null}
      {passOn ? null : <Notice>The date pass is switched off, so nobody is being charged.</Notice>}

      <nav aria-label="Show" className="flex flex-wrap gap-2">
        {paymentViews.map((tab) => (
          <Link
            key={tab.key}
            href={paymentsPath(tab.key)}
            aria-current={tab.key === view ? "page" : undefined}
            className={tab.key === view ? button.primary : button.quiet}
          >
            {tab.label}
          </Link>
        ))}
      </nav>

      {payments.length === 0 ? (
        <Empty>No payments here.</Empty>
      ) : (
        <div className="border-t border-ink">
          {payments.map((payment) => (
            <Item key={payment.payment_id} payment={payment} view={view} />
          ))}
        </div>
      )}
    </div>
  );
}
