import type { Metadata } from "next";
import Link from "next/link";
import { Figures } from "@/components/figures";
import { Empty } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrintButton } from "@/components/print-button";
import { requirePartner } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime } from "@/lib/format";
import { monthDay, monthName, paise, thisMonth } from "@/lib/partner/money";
import type { Ledger } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Earnings" };

export default async function EarningsPage({ searchParams }: PageProps<"/partner/earnings">) {
  const { partner } = await requirePartner();
  const { month: asked } = await searchParams;
  const month = monthDay(asked) ?? thisMonth();
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_ledger_list", { month });
  if (error) throw new Error(`partner_ledger_list failed: ${rpcCode(error)}`);
  const ledger = data as unknown as Ledger;

  const total = ledger.months.find((m) => m.month === month)?.total_paise ?? 0;
  const ever = ledger.months.reduce((sum, m) => sum + m.total_paise, 0);
  // The month being read is always on the list, even before it has anything.
  const months = [...new Set([thisMonth(), month, ...ledger.months.map((m) => m.month)])]
    .sort()
    .reverse();

  return (
    <div className="space-y-6">
      <PageHead
        context={`${partner.name} · shares are paid by bank transfer`}
        title="Earnings"
        actions={<PrintButton label="Print statement" />}
      />
      <Figures
        items={[
          { value: paise(total), label: monthName(month) },
          { value: paise(ever), label: "since you joined" },
        ]}
      />
      <nav aria-label="Months" className="flex flex-wrap gap-2 print:hidden">
        {months.map((m) => (
          <Link
            key={m}
            href={`/partner/earnings?month=${m.slice(0, 7)}`}
            aria-current={m === month ? "page" : undefined}
            className="inline-flex min-h-11 items-center rounded-chip border border-chip-line px-3 text-sm hover:bg-soft aria-[current=page]:border-ink aria-[current=page]:bg-ink aria-[current=page]:text-paper side:min-h-9"
          >
            {monthName(m)}
          </Link>
        ))}
      </nav>

      <section aria-labelledby="statement" className="space-y-2">
        <h2 id="statement" className="font-serif text-[28px] leading-tight">
          {monthName(month)}
        </h2>
        {ledger.lines.length === 0 ? (
          <Empty>
            Nothing in {monthName(month)}. A share appears here when a member you brought pays for a
            date pass.
          </Empty>
        ) : (
          <table className="table text-sm">
            <thead>
              <tr>
                <th scope="col">When</th>
                <th scope="col">What</th>
                <th scope="col">Amount</th>
              </tr>
            </thead>
            <tbody>
              {ledger.lines.map((line) => (
                <tr key={line.id}>
                  <td data-label="When">{formatDateTime(line.at)}</td>
                  <td data-label="What">
                    {line.kind === "share" ? "Share of a date pass" : "Taken back: pass refunded"}
                  </td>
                  <td data-label="Amount" className="tabular-nums">
                    {paise(line.amount_paise)}
                  </td>
                </tr>
              ))}
              <tr className="font-medium">
                <td colSpan={2} className="max-wide:hidden">
                  Total
                </td>
                <td data-label="Total" className="tabular-nums">
                  {paise(total)}
                </td>
              </tr>
            </tbody>
          </table>
        )}
      </section>
      <p className="max-w-prose text-xs text-ink2">
        A refunded date pass takes its share back. Write to us (below) if a transfer and this page don&apos;t
        agree.
      </p>
    </div>
  );
}
