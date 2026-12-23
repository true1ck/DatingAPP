import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, textLink } from "@/components/button";
import { ShareButtons } from "@/components/code-share";
import { EventList } from "@/components/event-list";
import { Figures } from "@/components/figures";
import { Empty } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { Standing } from "@/components/standing";
import { SubmitButton } from "@/components/submit-button";
import { sharePercent } from "@/lib/admin/partners";
import { requirePartner } from "@/lib/auth";
import { getDashboard } from "@/lib/partner/data";
import { paise } from "@/lib/partner/money";
import { qrModules, qrPath, QUIET } from "@/lib/partner/qr";
import type { Figures as Numbers } from "@/lib/rpc/partners";
import { makeReferralCode } from "./codes/actions";

export const metadata: Metadata = { title: "Overview" };

const heading = "mb-2 font-serif text-[28px] leading-tight";

const figures = (numbers: Numbers) => [
  { value: numbers.members_brought, label: "members you brought" },
  { value: numbers.verified, label: "passed the identity check" },
  { value: numbers.passes, label: "date passes they paid for" },
  { value: paise(numbers.share_paise), label: "your share" },
];

/** The link drawn as a QR code, for someone to scan from this screen. */
function Qr({ url }: { url: string }) {
  const modules = qrModules(url);
  const side = modules.length + 2 * QUIET;
  return (
    <svg
      viewBox={`0 0 ${side} ${side}`}
      role="img"
      aria-label="QR code of your link"
      shapeRendering="crispEdges"
      className="size-44 border border-hairline bg-paper fill-ink"
    >
      <path d={qrPath(modules)} />
    </svg>
  );
}

export default async function PartnerHome() {
  await requirePartner();
  const board = await getDashboard();
  const { partner, referral } = board;
  const link = referral
    ? { ...referral, event_id: null, uses: 0, max_uses: null, is_active: true }
    : null;

  return (
    <div className="space-y-8">
      <PageHead
        context="Partner dashboard"
        title={partner.name}
        actions={
          <Link href="/partner/events/new" className={button.primary}>
            New event
          </Link>
        }
      />
      <Standing />

      <section aria-labelledby="link" className="space-y-3">
        <h2 id="link" className={heading}>
          Your link
        </h2>
        {board.all_time.members_brought === 0 ? (
          <p className="text-sm">Share your link to bring your first members.</p>
        ) : null}
        {link ? (
          <div className="flex flex-col gap-4 wide:flex-row wide:items-start">
            {link.url ? <Qr url={link.url} /> : null}
            <div className="min-w-0 space-y-2">
              <p className="font-serif text-[32px] leading-none break-all">{link.code}</p>
              <p className="text-sm break-all">
                {link.url ?? "The link isn't set up yet. The code still works in the app."}
              </p>
              <ShareButtons code={link} />
              <p className="max-w-prose text-xs text-ink2">
                You earn {sharePercent(partner.share_bps)} of date passes paid by members you bring,
                for {partner.share_months} months after they join.
              </p>
            </div>
          </div>
        ) : (
          <ActionForm action={makeReferralCode}>
            <SubmitButton className={button.primary}>Make your link</SubmitButton>
          </ActionForm>
        )}
      </section>

      <section aria-labelledby="month">
        <h2 id="month" className={heading}>
          This month
        </h2>
        <Figures items={figures(board.month)} />
      </section>

      <section aria-labelledby="all">
        <h2 id="all" className={heading}>
          Since you joined
        </h2>
        <Figures items={figures(board.all_time)} />
      </section>

      <section aria-labelledby="upcoming">
        <h2 id="upcoming" className={heading}>
          Coming events
        </h2>
        {board.upcoming.length === 0 ? (
          <Empty>No events coming up.</Empty>
        ) : (
          <EventList events={board.upcoming} />
        )}
        <p className="mt-3 text-sm">
          <Link href="/partner/events" className={textLink}>
            All events
          </Link>
        </p>
      </section>
    </div>
  );
}
