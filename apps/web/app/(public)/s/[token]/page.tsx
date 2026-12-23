import type { Metadata } from "next";
import { notFound } from "next/navigation";
import type { ReactNode } from "react";
import { AutoRefresh } from "@/components/auto-refresh";
import { button, textLink } from "@/components/button";
import { mapsUrl, telUrl } from "@/lib/admin/safety";
import { formatDateTime, formatTime } from "@/lib/format";
import { getPublicConfig } from "@/lib/rpc/public";
import { getSharedDate } from "@/lib/rpc/shared-date";
import { checkinWords, isShareToken, type SharedDate } from "@/lib/share";

// Nothing personal in the title, and no description of anyone in previews.
export const metadata: Metadata = {
  title: "A shared date",
  description: "Someone shared their date plans with you.",
  robots: { index: false, follow: false, nocache: true },
  referrer: "no-referrer",
};

const heading = "font-serif text-[40px] leading-none text-balance wide:text-[52px]";

function Row({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="grid gap-1 border-b border-hairline py-3 wide:grid-cols-[8rem_1fr]">
      <dt className="text-xs font-medium text-ink2 wide:pt-0.5">{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}

function Shared({
  date,
  emergency,
  safetyPhone,
}: {
  date: SharedDate;
  emergency: string;
  safetyPhone: string | null;
}) {
  const checkin = checkinWords(date.checkin, date.first_name);
  const until = new Date(
    new Date(date.starts_at).getTime() + date.duration_min * 60_000,
  ).toISOString();

  return (
    <div className="max-w-xl space-y-6">
      <div className="space-y-3">
        <h1 className={heading}>{date.first_name}&apos;s date</h1>
        <p className="text-ink2">
          {date.first_name} shared this so that someone knows where they are.
        </p>
      </div>

      <section
        aria-labelledby="checkin"
        className={`border-y py-4 ${checkin.worry ? "border-t-danger border-b-hairline" : "border-t-ink border-b-hairline"}`}
      >
        <h2 id="checkin" className="font-serif text-[28px] leading-tight">
          {checkin.headline}
        </h2>
        <p className="mt-1">{checkin.text}</p>
      </section>

      <dl className="border-t border-ink">
        <Row label="When">
          {formatDateTime(date.starts_at)}, until about {formatTime(until)} (India time)
        </Row>
        <Row label="Where">
          <span className="block font-medium">{date.venue_name}</span>
          <span className="block">{date.venue_address}</span>
          <a
            href={mapsUrl(date.venue_name, date.venue_address)}
            target="_blank"
            rel="noreferrer noopener"
            className={`${textLink} inline-flex min-h-11 items-center`}
          >
            Open in a map
          </a>
        </Row>
      </dl>

      <section aria-labelledby="worried" className="space-y-3">
        <h2 id="worried" className="font-serif text-[28px] leading-tight">
          If you&apos;re worried
        </h2>
        <p>
          Call {date.first_name}. If you think they are in danger, call {emergency} now and tell them
          where the date is.
        </p>
        <div className="flex flex-wrap gap-2">
          <a href={telUrl(emergency)} className={button.primary}>
            Call {emergency}
          </a>
          {safetyPhone ? (
            <a href={telUrl(safetyPhone)} className={button.quiet}>
              Call Mila safety
            </a>
          ) : null}
        </div>
      </section>

      <p className="text-xs text-ink2">
        This page updates every minute and stops working {formatDateTime(date.expires_at)}.{" "}
        <a href="" className={textLink}>
          Check again
        </a>
      </p>
    </div>
  );
}

export default async function SharedDatePage({ params }: PageProps<"/s/[token]">) {
  const { token } = await params;
  if (!isShareToken(token)) notFound();
  const [result, config] = await Promise.all([getSharedDate(token), getPublicConfig()]);
  if (result.status === "ended") notFound();

  const emergency = config?.emergency_number || "112";
  return (
    <>
      <AutoRefresh seconds={60} />
      {result.status === "live" ? (
        <Shared date={result.date} emergency={emergency} safetyPhone={config?.safety_phone ?? null} />
      ) : (
        <div className="max-w-xl space-y-4">
          <h1 className={heading}>We can&apos;t check this right now</h1>
          <p>
            Something is wrong on our side. That says nothing about the person who sent you this.
            Try again in a minute.
          </p>
          <p>
            If you&apos;re worried, call them. If you think they are in danger, call {emergency}.
          </p>
          <div className="flex flex-wrap gap-2">
            <a href="" className={button.primary}>
              Try again
            </a>
            <a href={telUrl(emergency)} className={button.quiet}>
              Call {emergency}
            </a>
          </div>
        </div>
      )}
    </>
  );
}
