import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, input, textLink } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import { Summary } from "@/components/summary";
import { VenueForm, type Area } from "@/components/venue-form";
import {
  addDays,
  canCancel,
  cancelEffect,
  cancelledBy,
  heldWords,
  indianClock,
  indianDay,
  LOW_SUPPLY,
  slotDays,
  type SlotDay,
  type SlotHistory,
  supplyByCity,
  venueError,
  venueNotice,
} from "@/lib/admin/venues";
import { requireStaff } from "@/lib/auth";
import { supabaseEnv } from "@/lib/env";
import { rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime, weekdayName } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import type { AdminPartner } from "@/lib/rpc/partners";
import type { AdminSlot, AdminVenue } from "@/lib/rpc/venues";
import { createClient } from "@/lib/supabase/server";
import { addTimes, cancelTime } from "../actions";

export const metadata: Metadata = { title: "Café" };

const DAYS_SHOWN = 7;
const label = "mb-1 block text-xs font-medium text-ink2";
const heading = "mb-2 font-serif text-[28px] leading-tight";

/** "Dates at once" and "minutes per date", the same in both forms. */
function Size({ form }: { form: string }) {
  return (
    <div className="grid grid-cols-2 gap-3">
      <div>
        <label htmlFor={`${form}-capacity`} className={label}>
          Dates at the same time
        </label>
        <input
          id={`${form}-capacity`}
          name="capacity"
          type="number"
          min={1}
          max={20}
          required
          defaultValue={2}
          className={input}
        />
      </div>
      <div>
        <label htmlFor={`${form}-duration`} className={label}>
          Minutes per date
        </label>
        <input
          id={`${form}-duration`}
          name="duration_min"
          type="number"
          min={15}
          max={240}
          required
          defaultValue={75}
          className={input}
        />
      </div>
    </div>
  );
}

function AddTimes({ venueId, open }: { venueId: string; open: boolean }) {
  const today = indianDay(new Date());
  const tomorrow = addDays(today, 1);
  return (
    <div className="max-w-xl border-t border-ink">
      <details open={open} className="group">
        <Summary className="border-b border-hairline">Add weekly times</Summary>
        <ActionForm action={addTimes} className="py-4">
          <input type="hidden" name="venue_id" value={venueId} />
          <input type="hidden" name="repeat" value="weekly" />
          <fieldset>
            <legend className={label}>Days</legend>
            <div className="flex flex-wrap gap-2">
              {[1, 2, 3, 4, 5, 6, 7].map((day) => (
                <label
                  key={day}
                  className="inline-flex min-h-11 cursor-pointer items-center gap-2 rounded-chip border border-chip-line px-3 text-sm has-checked:border-ink has-checked:bg-soft side:min-h-9"
                >
                  <input type="checkbox" name="days" value={day} className="size-4 accent-ink" />
                  {weekdayName(day).slice(0, 3)}
                </label>
              ))}
            </div>
          </fieldset>
          <fieldset>
            <legend className={label}>Start times (up to four)</legend>
            <div className="grid grid-cols-2 gap-2 wide:grid-cols-4">
              {[1, 2, 3, 4].map((n) => (
                <input
                  key={n}
                  type="time"
                  name={`time_${n}`}
                  aria-label={`Time ${n}`}
                  required={n === 1}
                  className={input}
                />
              ))}
            </div>
          </fieldset>
          <div className="grid grid-cols-2 gap-3">
            <div>
              <label htmlFor="weekly-from" className={label}>
                Starting
              </label>
              <input
                id="weekly-from"
                name="from_date"
                type="date"
                min={today}
                required
                defaultValue={tomorrow}
                className={input}
              />
            </div>
            <div>
              <label htmlFor="weekly-weeks" className={label}>
                For how many weeks
              </label>
              <select id="weekly-weeks" name="weeks" defaultValue="4" className={input}>
                {[1, 2, 3, 4, 5, 6, 7, 8].map((n) => (
                  <option key={n} value={n}>
                    {n}
                  </option>
                ))}
              </select>
            </div>
          </div>
          <Size form="weekly" />
          <SubmitButton className={button.primary}>Add weekly times</SubmitButton>
        </ActionForm>
      </details>
      <details className="group">
        <Summary className="border-b border-hairline">Add one time</Summary>
        <ActionForm action={addTimes} className="py-4">
          <input type="hidden" name="venue_id" value={venueId} />
          <input type="hidden" name="repeat" value="once" />
          <div className="grid grid-cols-2 gap-3">
            <div>
              <label htmlFor="once-date" className={label}>
                Date
              </label>
              <input id="once-date" name="from_date" type="date" min={today} required className={input} />
            </div>
            <div>
              <label htmlFor="once-time" className={label}>
                Start time
              </label>
              <input id="once-time" name="time_1" type="time" required className={input} />
            </div>
          </div>
          <Size form="once" />
          <SubmitButton className={button.quiet}>Add this time</SubmitButton>
        </ActionForm>
      </details>
    </div>
  );
}

function when(slot: AdminSlot) {
  return `${formatDate(indianDay(slot.starts_at))}, ${indianClock(slot.starts_at)}`;
}

/** The chosen time: what is on it, and cancelling it after saying what that does. */
/** Why a time came off sale, who took it off, and whose dates were on it. */
function Cancelled({ history }: { history: SlotHistory }) {
  if (history.cancellations.length === 0 && history.dates.length === 0) return null;
  return (
    <div className="space-y-2 text-sm">
      {history.cancellations.map((c) => (
        <p key={c.at} className="break-words">
          Cancelled {formatDateTime(c.at)} by {cancelledBy(c)}
          {c.reason ? `: “${c.reason}”` : "."}
        </p>
      ))}
      {history.dates.length > 0 ? (
        <ul aria-label="Dates that were on this time" className="border-l border-hairline pl-3">
          {history.dates.map((date, i) => (
            <li key={`${date.date_id}-${i}`}>
              {date.members.map((m, j) => (
                <span key={m.id}>
                  {j > 0 ? " and " : ""}
                  <Link href={`/admin/members/${m.id}`} className={textLink}>
                    {m.first_name || "Unnamed"}
                  </Link>
                </span>
              ))}{" "}
              · {heldWords(date)}
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  );
}

function Chosen({
  venueId,
  slot,
  history,
}: {
  venueId: string;
  slot: AdminSlot;
  history: SlotHistory | null;
}) {
  const back = `/admin/venues/${venueId}#times`;
  return (
    <section
      id="time"
      aria-labelledby="time-title"
      className="max-w-xl space-y-3 border-y border-t-ink border-b-hairline py-4"
    >
      <h3 id="time-title" className="font-serif text-[24px] leading-tight">
        {when(slot)}
      </h3>
      <p className="text-sm text-ink2">
        {slot.duration_min} minutes · {slot.booked} of {slot.capacity} places taken
      </p>
      {history ? <Cancelled history={history} /> : null}
      {slot.cancelled_at ? (
        <p className="text-sm">This time was cancelled. Adding it again brings it back.</p>
      ) : !canCancel(slot) ? (
        <p className="text-sm">This time has started or is over.</p>
      ) : (
        <ActionForm key={slot.id} action={cancelTime}>
          <input type="hidden" name="venue_id" value={venueId} />
          <input type="hidden" name="slot_id" value={slot.id} />
          <p className="text-sm">{cancelEffect(slot.booked)}</p>
          <div>
            <label htmlFor="reason" className={label}>
              Why it is cancelled (kept in the record)
            </label>
            <input id="reason" name="reason" required minLength={5} maxLength={500} className={input} />
          </div>
          <div className="flex flex-wrap gap-2">
            <SubmitButton className={button.danger}>Cancel this time</SubmitButton>
            <Link href={back} className={button.quiet}>
              Keep it
            </Link>
          </div>
        </ActionForm>
      )}
    </section>
  );
}

function Days({ venueId, days, chosen }: { venueId: string; days: SlotDay[]; chosen?: string }) {
  const now = new Date();
  return (
    <ul>
      {days.map(({ day, slots: times }) => (
        <li key={day} className="flex flex-col gap-2 border-b border-hairline py-2 lg:flex-row">
          <span className="w-44 shrink-0 pt-2 text-sm font-medium">{formatDate(day)}</span>
          <ul className="flex flex-wrap gap-2">
            {times.map((slot) => {
              const past = new Date(slot.starts_at) <= now;
              const state = slot.cancelled_at
                ? "cancelled"
                : `${slot.booked} of ${slot.capacity} taken`;
              const text = (
                <>
                  <span className={slot.cancelled_at ? "line-through" : "font-medium"}>
                    {indianClock(slot.starts_at)}
                  </span>
                  <span className="text-xs text-ink2">{state}</span>
                </>
              );
              const shape =
                "flex min-h-11 items-center gap-2 rounded-chip border px-3 text-sm side:min-h-9";
              return (
                <li key={slot.id}>
                  {past ? (
                    <span className={`${shape} border-hairline text-ink2`}>{text}</span>
                  ) : (
                    <Link
                      href={`/admin/venues/${venueId}?slot=${slot.id}#time`}
                      aria-current={slot.id === chosen ? "true" : undefined}
                      className={`${shape} hover:bg-soft aria-[current=true]:bg-soft ${
                        slot.booked > 0 && !slot.cancelled_at ? "border-ink" : "border-chip-line"
                      }`}
                    >
                      {text}
                    </Link>
                  )}
                </li>
              );
            })}
          </ul>
        </li>
      ))}
    </ul>
  );
}

/** The next week of times; the weeks after it are folded away to keep the page short. */
function Times({ venueId, slots, chosen }: { venueId: string; slots: AdminSlot[]; chosen?: string }) {
  const days = slotDays(slots);
  const later = days.slice(DAYS_SHOWN);
  return (
    <div className="border-t border-ink">
      <Days venueId={venueId} days={days.slice(0, DAYS_SHOWN)} chosen={chosen} />
      {later.length > 0 ? (
        <details open={later.some((d) => d.slots.some((slot) => slot.id === chosen))} className="group">
          <Summary className="border-b border-hairline">
            Later times ({later.length} more {later.length === 1 ? "day" : "days"})
          </Summary>
          <Days venueId={venueId} days={later} chosen={chosen} />
        </details>
      ) : null}
    </div>
  );
}

/** How long members of each area take to get here, as used to choose what to offer. */
function Travel({ areas, minutes }: { areas: Area[]; minutes: { from_area: string; minutes: number }[] }) {
  return (
    <details className="group max-w-xl border-t border-ink">
      <Summary className="border-b border-hairline">Travel times to this area</Summary>
      <p className="py-3 text-sm text-ink2">
        Members are offered the cafés that are quickest for both of them. These are the estimates
        used; they can&apos;t be changed here yet.
      </p>
      {minutes.length === 0 ? (
        <Empty>No travel times are on file for this area, so its times are offered last.</Empty>
      ) : (
        <table className="w-full border-collapse text-left text-sm">
          <thead>
            <tr className="border-b border-ink text-xs text-ink2">
              <th scope="col" className="py-2 font-medium">
                From
              </th>
              <th scope="col" className="py-2 text-right font-medium">
                Minutes
              </th>
            </tr>
          </thead>
          <tbody>
            {minutes.map((row) => (
              <tr key={row.from_area} className="border-b border-hairline">
                <td className="py-2">{areas.find((a) => a.id === row.from_area)?.name}</td>
                <td className="py-2 text-right tabular-nums">{row.minutes}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </details>
  );
}

export default async function VenuePage({
  params,
  searchParams,
}: PageProps<"/admin/venues/[id]">) {
  await requireStaff(ownerOnly);
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const supabase = await createClient();
  const [listed, cities, areas, partners] = await Promise.all([
    supabase.rpc("admin_venues"),
    supabase.from("cities").select("code, name, weekly_matching_open").order("code"),
    supabase.from("areas").select("id, city_code, name").order("name"),
    supabase.rpc("admin_partners"),
  ]);
  if (listed.error) return <ErrorNotice>{venueError(rpcCode(listed.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  if (partners.error) throw new Error(`could not list partners: ${partners.error.code}`);
  if (areas.error) throw new Error(`could not list areas: ${areas.error.code}`);

  const venues = listed.data as unknown as AdminVenue[];
  const venue = venues.find((v) => v.id === id);
  if (!venue) {
    return (
      <div className="space-y-6">
        <PageHead title="Venues" />
        <Empty>That café doesn&apos;t exist.</Empty>
        <Link href="/admin/venues" className={button.quiet}>
          All venues
        </Link>
      </div>
    );
  }

  const [times, travel] = await Promise.all([
    supabase.rpc("admin_venue_slots", { venue_id: venue.id }),
    supabase
      .from("area_travel_minutes")
      .select("from_area, minutes")
      .eq("to_area", venue.area_id)
      .order("minutes"),
  ]);
  if (times.error) throw new Error(`admin_venue_slots failed: ${rpcCode(times.error)}`);
  if (travel.error) throw new Error(`could not read travel times: ${travel.error.code}`);

  const slots = times.data as unknown as AdminSlot[];
  const chosen = slots.find((s) => s.id === query.slot);
  let history: SlotHistory | null = null;
  if (chosen) {
    const told = await supabase.rpc("admin_slot_history", { slot_id: chosen.id });
    if (told.error) throw new Error(`admin_slot_history failed: ${rpcCode(told.error)}`);
    history = told.data as unknown as SlotHistory;
  }
  const upcoming = slots.some((s) => canCancel(s));
  const partnerOff = (partners.data as unknown as AdminPartner[]).some(
    (p) => p.id === venue.partner_id && !p.is_active,
  );
  const city = cities.data.find((c) => c.code === venue.city_code);
  const supply = supplyByCity(cities.data, venues).find((c) => c.code === venue.city_code);
  const message = venueError(query.error);
  const notice = venueNotice(query);
  const photo = venue.photo_path
    ? `${supabaseEnv().publicUrl}/storage/v1/object/public/venue-assets/${venue.photo_path}`
    : null;

  return (
    <div className="space-y-8">
      <PageHead
        context={
          <>
            <Link href="/admin/venues" className={textLink}>
              All venues
            </Link>
            {" · "}
            {[
              venue.area,
              city?.name,
              venue.is_test ? "test café" : null,
              venue.is_active ? null : "closed",
              venue.partner_name
                ? `partner: ${venue.partner_name}${partnerOff ? " (switched off)" : ""}`
                : null,
            ]
              .filter(Boolean)
              .join(" · ")}
          </>
        }
        title={venue.name}
      />
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      {notice ? <Notice>{notice}</Notice> : null}
      {supply?.low && !venue.is_test ? (
        <ErrorNotice>
          {supply.name} has {supply.free} free {supply.free === 1 ? "place" : "places"} in the next
          7 days. It needs at least {LOW_SUPPLY}:{" "}
          {venue.is_active ? "add times below." : "add times at a café that is open."}
        </ErrorNotice>
      ) : null}
      {venue.is_active ? null : (
        <Notice>
          This café is closed: none of its times are offered.
          {partnerOff ? " Its partner is switched off, so it can't be opened until that is undone." : null}
        </Notice>
      )}

      <section aria-labelledby="times" className="space-y-4">
        <h2 id="times" className={heading}>
          Times
        </h2>
        {chosen ? <Chosen venueId={venue.id} slot={chosen} history={history} /> : null}
        <AddTimes venueId={venue.id} open={!upcoming} />
        {slots.length === 0 ? (
          <Empty>No times yet. Add some and matched pairs can book here.</Empty>
        ) : (
          <>
            <p className="text-sm text-ink2">
              Choose a time to see it or cancel it. Times are Indian time.
            </p>
            <Times venueId={venue.id} slots={slots} chosen={chosen?.id} />
          </>
        )}
      </section>

      <section aria-labelledby="details" className="space-y-4">
        <h2 id="details" className={heading}>
          Café details
        </h2>
        <VenueForm
          venue={venue}
          cities={cities.data}
          areas={areas.data}
          partners={partners.data as unknown as AdminPartner[]}
          photo={photo}
        />
      </section>

      <Travel areas={areas.data} minutes={travel.data} />
    </div>
  );
}
