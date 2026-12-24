import type { Metadata } from "next";
import { ActionForm } from "@/components/action-form";
import { AutoRefresh } from "@/components/auto-refresh";
import { button, input } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import { requirePartner } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import {
  closedWords,
  datesNotice,
  indianDate,
  onIt,
  splitTimes,
  timeWords,
  type CafeDates,
  type CafeTime,
} from "@/lib/partner/dates";
import { createClient } from "@/lib/supabase/server";
import { cannotHost, closeDays } from "./actions";

export const metadata: Metadata = { title: "Dates" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

function Times({ times, many }: { times: CafeTime[]; many: boolean }) {
  return (
    <ul>
      {times.map((time) => (
        <li key={time.slot_id} className="border-b border-hairline py-2">
          <div className="flex flex-wrap items-baseline justify-between gap-x-4">
            <p className="font-medium">
              {timeWords(time)}
              {many ? <span className="font-normal text-ink2"> · {time.venue}</span> : null}
            </p>
            <p className="text-sm break-words">{onIt(time)}</p>
          </div>
          <ActionForm action={cannotHost} summary="We can't host this">
            <input type="hidden" name="slot_id" value={time.slot_id} />
            <p className="text-sm">
              The time is taken off. Anyone on it is told, refunded what they paid and offered other
              times.
            </p>
            <div>
              <label htmlFor={`reason-${time.slot_id}`} className="mb-1 block text-xs font-medium text-ink2">
                Why (only Mila&apos;s staff read this)
              </label>
              <textarea
                id={`reason-${time.slot_id}`}
                name="reason"
                required
                minLength={5}
                maxLength={500}
                rows={2}
                className={input}
              />
            </div>
            <SubmitButton className={button.quiet}>Take {timeWords(time)} off</SubmitButton>
          </ActionForm>
        </li>
      ))}
    </ul>
  );
}

const label = "mb-1 block text-xs font-medium text-ink2";

/** For a holiday or a broken machine: one form for every time on those days. */
function CloseDays({ today }: { today: string }) {
  return (
    <ActionForm action={closeDays} summary="Close a day or more" className="space-y-3">
      <p className="text-sm">
        Every time on those days is taken off. Anyone on one is told, refunded what they paid and
        offered other times.
      </p>
      <div className="flex flex-wrap gap-3">
        <div>
          <label htmlFor="first-day" className={label}>
            First day closed
          </label>
          <input id="first-day" name="first_day" type="date" required min={today} className={input} />
        </div>
        <div>
          <label htmlFor="last-day" className={label}>
            Last day closed (leave empty for one day)
          </label>
          <input id="last-day" name="last_day" type="date" min={today} className={input} />
        </div>
      </div>
      <div>
        <label htmlFor="close-reason" className={label}>
          Why (only Mila&apos;s staff read this)
        </label>
        <textarea
          id="close-reason"
          name="reason"
          required
          minLength={5}
          maxLength={500}
          rows={2}
          className={input}
        />
      </div>
      <SubmitButton className={button.quiet}>Close these days</SubmitButton>
    </ActionForm>
  );
}

export default async function DatesPage({ searchParams }: PageProps<"/partner/dates">) {
  await requirePartner();
  const { done, closed, moved } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_dates");
  if (error) return <ErrorNotice>{`That didn't load (${rpcCode(error)}).`}</ErrorNotice>;
  const { venues, times } = data as unknown as CafeDates;
  const { booked, open } = splitTimes(times);
  const count = (value: unknown) => (typeof value === "string" && /^\d{1,4}$/.test(value) ? Number(value) : 0);
  const notice =
    typeof closed === "string" ? closedWords(count(closed), count(moved)) : datesNotice(done);
  const many = venues.length > 1;

  return (
    <div className="max-w-2xl space-y-8">
      <PageHead context="First dates at your café" title="Dates" />
      {notice ? <Notice>{notice}</Notice> : null}
      {venues.length === 0 ? (
        <Empty>None of your places takes first dates. Write to us (below) if one should.</Empty>
      ) : (
        <>
          {/* A booking made while the page is open shows up by itself. */}
          <AutoRefresh seconds={60} />
          {venues.map((venue) => (
            <p key={venue.name} className="text-sm break-words">
              The order for a first date{many ? ` at ${venue.name}` : ""}:{" "}
              <span className="font-medium">{venue.menu ?? "not agreed yet. Write to us."}</span>
            </p>
          ))}
          <CloseDays today={indianDate(new Date())} />
          <section aria-labelledby="booked" className="space-y-2">
            <h2 id="booked" className={heading}>
              Tables to hold
            </h2>
            {booked.length === 0 ? (
              <Empty>No dates booked yet. We email you when one is.</Empty>
            ) : (
              <Times times={booked} many={many} />
            )}
          </section>
          <section aria-labelledby="open" className="space-y-2">
            <h2 id="open" className={heading}>
              Times on offer, next three weeks
            </h2>
            {open.length === 0 ? (
              <Empty>No other times are on offer.</Empty>
            ) : (
              <Times times={open} many={many} />
            )}
          </section>
        </>
      )}
    </div>
  );
}
