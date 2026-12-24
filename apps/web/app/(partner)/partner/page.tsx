import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, textLink } from "@/components/button";
import { ShareButtons } from "@/components/code-share";
import { EventList } from "@/components/event-list";
import { Figures } from "@/components/figures";
import { Empty } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PlaceEvents } from "@/components/place-events";
import { QrCode } from "@/components/qr-code";
import { Standing } from "@/components/standing";
import { SubmitButton } from "@/components/submit-button";
import { sharePercent } from "@/lib/admin/partners";
import { requirePartner } from "@/lib/auth";
import { getDashboard } from "@/lib/partner/data";
import { comingTables, onIt, timeWords, type CafeDates } from "@/lib/partner/dates";
import { paise } from "@/lib/partner/money";
import type { Figures as Numbers } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";
import { makeReferralCode } from "./codes/actions";

export const metadata: Metadata = { title: "Overview" };

const heading = "mb-2 font-serif text-[28px] leading-tight";

const figures = (numbers: Numbers) => [
  { value: numbers.members_brought, label: "members you brought" },
  { value: numbers.verified, label: "passed the identity check" },
  { value: numbers.passes, label: "date passes they paid for" },
  { value: paise(numbers.share_paise), label: "your share" },
];

export default async function PartnerHome() {
  await requirePartner();
  const supabase = await createClient();
  const [board, dates] = await Promise.all([getDashboard(), supabase.rpc("partner_dates")]);
  const { partner, referral } = board;
  // A café lands here: who is coming comes first. Other partners have no venues.
  const cafe = dates.error ? null : (dates.data as unknown as CafeDates);
  const tables = cafe ? comingTables(cafe.times) : [];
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

      {cafe && cafe.venues.length > 0 ? (
        <section aria-labelledby="tables">
          <h2 id="tables" className={heading}>
            First dates this week
          </h2>
          {tables.length === 0 ? (
            <Empty>No tables to hold in the next 7 days.</Empty>
          ) : (
            <ul className="border-t border-ink">
              {tables.map((time) => (
                <li
                  key={time.slot_id}
                  className="flex flex-wrap items-baseline justify-between gap-x-4 border-b border-hairline py-2"
                >
                  <p className="font-medium">
                    {time.today ? "Today · " : ""}
                    {timeWords(time)}
                  </p>
                  <p className="text-sm break-words">{onIt(time)}</p>
                </li>
              ))}
            </ul>
          )}
          <p className="mt-3 text-sm">
            <Link href="/partner/dates" className={textLink}>
              All times, and closing a day
            </Link>
          </p>
        </section>
      ) : null}

      <PlaceEvents />

      <section aria-labelledby="link" className="space-y-3">
        <h2 id="link" className={heading}>
          Your link
        </h2>
        {board.all_time.members_brought === 0 ? (
          <p className="text-sm">Share your link to bring your first members.</p>
        ) : null}
        {link ? (
          <div className="flex flex-col gap-4 wide:flex-row wide:items-start">
            {link.url ? <QrCode
              url={link.url}
              label="QR code of your link"
              className="size-44 border border-hairline"
            /> : null}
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
