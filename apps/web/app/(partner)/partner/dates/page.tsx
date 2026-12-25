import type { Metadata } from "next";
import { ActionForm } from "@/components/action-form";
import { AutoRefresh } from "@/components/auto-refresh";
import { CloseDaysForm } from "@/components/close-days-form";
import { button, input } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PlaceEvents } from "@/components/place-events";
import { SubmitButton } from "@/components/submit-button";
import { requirePartner } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import {
  closedWords,
  datesNotice,
  indianDate,
  onIt,
  splitTimes,
  takeOffWords,
  timeWords,
  type AttendanceDate,
  type CafeDates,
  type CafeTime,
} from "@/lib/partner/dates";
import { createClient } from "@/lib/supabase/server";
import { cannotHost, closeDays, recordAttendance } from "./actions";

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
            <p className="text-sm">{takeOffWords(time)}</p>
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

const answers = [
  ["yes", "Came", true],
  ["no", "Didn't come", false],
  ["unknown", "Don't know", null],
] as const;

/** Did each of them come? Only for dates that have started. */
function Attendance({ dates, many }: { dates: AttendanceDate[]; many: boolean }) {
  return (
    <ul>
      {dates.map((date) => {
        const names = date.people.map((p) => p.first_name || "Unnamed");
        const saved = date.people.filter((p) => p.came !== null);
        return (
          <li key={date.date_id} className="border-b border-hairline py-2">
            <p className="font-medium">
              {timeWords(date)}
              {many ? <span className="font-normal text-ink2"> · {date.venue}</span> : null}
            </p>
            <p className="text-sm break-words">
              {saved.length === 0
                ? names.join(" and ")
                : date.people
                    .map((p, i) =>
                      p.came === null ? names[i] : `${names[i]} ${p.came ? "came" : "didn't come"}`,
                    )
                    .join(" · ")}
            </p>
            <ActionForm
              key={date.people.map((p) => String(p.came)).join()}
              action={recordAttendance}
              summary={saved.length === 0 ? "Say who came" : "Change what you said"}
            >
              <input type="hidden" name="date_id" value={date.date_id} />
              {date.people.map((person, i) => (
                <fieldset key={i}>
                  <legend className="text-sm font-medium">{names[i]}</legend>
                  <div className="flex flex-wrap gap-x-4">
                    {answers.map(([value, text, came]) => (
                      <label key={value} className="flex min-h-11 items-center gap-2 text-sm side:min-h-9">
                        <input
                          type="radio"
                          name={i === 0 ? "first_came" : "second_came"}
                          value={value}
                          defaultChecked={person.came === came}
                          className="size-5 shrink-0 accent-ink"
                        />
                        {text}
                      </label>
                    ))}
                  </div>
                </fieldset>
              ))}
              <SubmitButton className={button.primary}>Save</SubmitButton>
            </ActionForm>
          </li>
        );
      })}
    </ul>
  );
}

export default async function DatesPage({ searchParams }: PageProps<"/partner/dates">) {
  await requirePartner();
  const { done, closed, moved, events } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_dates");
  if (error) return <ErrorNotice>{`That didn't load (${rpcCode(error)}).`}</ErrorNotice>;
  const { venues, times } = data as unknown as CafeDates;
  const past = await supabase.rpc("partner_attendance");
  if (past.error) return <ErrorNotice>{`That didn't load (${rpcCode(past.error)}).`}</ErrorNotice>;
  const started = past.data as unknown as AttendanceDate[];
  const { booked, open } = splitTimes(times);
  const count = (value: unknown) => (typeof value === "string" && /^\d{1,4}$/.test(value) ? Number(value) : 0);
  const notice =
    typeof closed === "string"
      ? closedWords(count(closed), count(moved), count(events))
      : datesNotice(done);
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
          {/* For a holiday or a broken machine: one form for every time on those days. */}
          <CloseDaysForm today={indianDate(new Date())} action={closeDays} />
          <PlaceEvents />
          {started.length > 0 ? (
            <section aria-labelledby="came" className="space-y-2">
              <h2 id="came" className={heading}>
                Did they come?
              </h2>
              <p className="text-sm">
                Tell us who turned up. Mila&apos;s safety team reads it if one of them says the other
                didn&apos;t.
              </p>
              <Attendance dates={started} many={many} />
            </section>
          ) : null}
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
