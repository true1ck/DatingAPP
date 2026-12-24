import type { Metadata } from "next";
import Link from "next/link";
import { button } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PaymentItem } from "@/components/payment-item";
import { PaymentSearch } from "@/components/payment-search";
import { memberNotice } from "@/lib/admin/members";
import {
  PAYMENT_LIMIT,
  paymentsError,
  paymentsPath,
  paymentView,
  paymentViews,
  type Payment,
} from "@/lib/admin/payments";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { moneyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Payments" };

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
            ? `The newest ${PAYMENT_LIMIT}; search for an older one`
            : "Date passes, newest first"
        }
        title="Payments"
      />
      {notice ? <Notice>{notice}</Notice> : null}
      {passOn ? null : <Notice>The date pass is switched off, so nobody is being charged.</Notice>}

      {/* A search is put away again by changing list or by doing something. */}
      <PaymentSearch key={`${view}:${String(params.done ?? "")}`}>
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
              <PaymentItem key={payment.payment_id} payment={payment} view={view} />
            ))}
          </div>
        )}
      </PaymentSearch>
    </div>
  );
}
