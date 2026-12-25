import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, textLink } from "@/components/button";
import { EventPicture, Terms } from "@/components/event-facts";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { CancelEventForm } from "@/components/cancel-event-form";
import { ReasonForm } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { VenueShut } from "@/components/venue-shut";
import {
  changedWords,
  endedWords,
  eventError,
  eventNotice,
  firstDateWords,
  type EventSummary,
  type SentBack,
} from "@/lib/admin/events";
import { kindLabel } from "@/lib/admin/partners";
import { requireStaff } from "@/lib/auth";
import { supabaseEnv } from "@/lib/env";
import { rpcCode } from "@/lib/errors";
import { onPublicApi } from "@/lib/event-images";
import { ageWords, balanceWords, eventWhen, priceWords } from "@/lib/events";
import { formatDate, waitingFor } from "@/lib/format";
import { eventRoles, hasRole, ownerOnly, reviewerRoles } from "@/lib/roles";
import type { LiveEvent, WaitingEvent } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";
import { approveEvent, returnEvent } from "./actions";

export const metadata: Metadata = { title: "Events" };

function Waiting({
  event,
  city,
  owner,
}: {
  event: WaitingEvent & SentBack;
  city: string;
  owner: boolean;
}) {
  const heading = `event-${event.event_id}`;
  const image = event.image_url ? onPublicApi(supabaseEnv().publicUrl, event.image_url) : null;
  return (
    <article aria-labelledby={heading} className="space-y-3 border-b border-ink pb-6">
      <div className="flex flex-wrap items-center gap-2">
        <Badge>Waiting {waitingFor(event.submitted_at)}</Badge>
        {event.change_of_live ? <Badge tone="strong">Change to a live event</Badge> : null}
        {event.partner.vetted ? null : <Badge tone="urgent">Host not vetted</Badge>}
        {event.partner.vetted && !event.partner.live ? (
          <Badge tone="warn">Host hidden or switched off</Badge>
        ) : null}
        {event.is_test ? <Badge>Test café</Badge> : null}
      </div>
      <div>
        <h2 id={heading} className="font-serif text-[30px] leading-tight break-words">
          {event.title}
        </h2>
        <p className="text-sm">
          By{" "}
          {owner ? (
            <Link href={`/admin/partners/${event.partner.id}`} className={textLink}>
              {event.partner.name}
            </Link>
          ) : (
            event.partner.name
          )}{" "}
          · {kindLabel(event.partner.kind)} · {city}
        </p>
        {event.change_of_live ? (
          <p className="text-sm">
            Members see the approved version until you decide. Changed:{" "}
            <strong>{changedWords(event.changed)}</strong>. Below is how it would read.
          </p>
        ) : null}
      </div>
      <Terms
        items={[
          ["When", eventWhen(event.starts_at, event.ends_at)],
          [
            "Where",
            event.venue
              ? `${event.venue.name}, ${event.venue.area}. ${event.venue.address}`
              : "No café chosen",
          ],
          ["Places", String(event.capacity)],
          ["Ages", ageWords(event.age_min, event.age_max)],
          ["Kept for women", balanceWords(event.target_women_share)],
          ["Price", priceWords(event.price_paise)],
        ]}
      />
      {event.place ? (
        <p className="max-w-prose border-y border-t-ink border-b-hairline py-3 text-sm break-words">
          <strong>This place is run by {event.place.partner}, not the host.</strong>{" "}
          {event.place.can_be_told
            ? "They are emailed when you approve. If you doubt they have agreed, ask them first."
            : "We have no address to tell them: ring them before you approve."}
        </p>
      ) : null}
      {event.venue_shut ? (
        <VenueShut
          eventId={event.event_id}
          waiting={event.approve_held ? (event.change_of_live ? "move" : "new") : undefined}
        />
      ) : null}
      {firstDateWords(event.first_dates) ? (
        <p className="max-w-prose border-y border-t-ink border-b-hairline py-3 text-sm">
          <strong>First-date times at this café while it runs:</strong>{" "}
          {firstDateWords(event.first_dates)}. They stay on offer to members: if the café can&apos;t
          serve both, take them off under Venues or ask it to.
        </p>
      ) : null}
      {event.description ? (
        <p className="max-w-prose text-sm break-words whitespace-pre-line">{event.description}</p>
      ) : (
        <p className="text-sm text-ink2">No description.</p>
      )}
      {image ? <EventPicture src={image} title={event.title} /> : null}
      {event.history.length > 0 ? (
        <div className="max-w-prose border-l border-ink pl-3 text-sm">
          <p className="font-medium">Sent back before</p>
          <ul>
            {event.history.map((entry) => (
              <li key={entry.at} className="break-words">
                {formatDate(entry.at)}: {entry.note ?? "no note"}
              </li>
            ))}
          </ul>
        </div>
      ) : null}
      {event.approve_held ? (
        <p className="text-sm font-medium">Approving waits for the café&apos;s yes, above.</p>
      ) : (
        <ActionForm action={approveEvent}>
          <input type="hidden" name="event_id" value={event.event_id} />
          <input type="hidden" name="change" value={event.change_of_live ? "yes" : "no"} />
          <SubmitButton className={button.primary}>
            {event.change_of_live ? "Approve the change" : "Approve"}
          </SubmitButton>
        </ActionForm>
      )}
      <div className="max-w-xl border-t border-hairline">
        <ReasonForm
          id={`note-${event.event_id}`}
          summary={event.change_of_live ? "Refuse the change" : "Ask for changes"}
          effect={
            event.change_of_live
              ? "The event stays as members see it now. The host reads your note and can change it and send it again."
              : "The event goes back to the host as a draft, with your note. They can edit it and send it again."
          }
          label="What needs to change (the host reads this)"
          confirm={event.change_of_live ? "Refuse it" : "Send it back"}
          fields={{ event_id: event.event_id, change: event.change_of_live ? "yes" : "no" }}
          action={returnEvent}
        />
      </div>
    </article>
  );
}

function Live({ event, city, owner }: { event: LiveEvent; city: string; owner: boolean }) {
  const heading = `live-${event.event_id}`;
  return (
    <li aria-labelledby={heading} className="border-b border-hairline py-3">
      <div className="flex flex-wrap items-center gap-2">
        <h3 id={heading} className="font-serif text-[22px] leading-tight break-words">
          {event.title}
        </h3>
        {event.change_waiting ? <Badge tone="warn">A change is waiting</Badge> : null}
        {event.is_test ? <Badge>Test café</Badge> : null}
      </div>
      <p className="text-sm">
        {eventWhen(event.starts_at, event.ends_at)} · {event.venue_name} · {city}
      </p>
      <p className="text-sm text-ink2">
        By{" "}
        {owner ? (
          <Link href={`/admin/partners/${event.host.id}`} className={textLink}>
            {event.host.name}
          </Link>
        ) : (
          event.host.name
        )}{" "}
        · {event.going} of {event.capacity} going
        {event.waitlisted > 0 ? `, ${event.waitlisted} waiting` : ""}
      </p>
      {event.venue_shut ? <VenueShut eventId={event.event_id} /> : null}
      <p>
        <Link
          href={`/admin/events/${event.event_id}`}
          aria-describedby={heading}
          className={`${textLink} inline-flex min-h-11 items-center text-sm side:min-h-9`}
        >
          Guests and details
        </Link>
      </p>
      <div className="max-w-xl [&>details]:border-b-0">
        <CancelEventForm eventId={event.event_id} />
      </div>
    </li>
  );
}

export default async function EventsPage({ searchParams }: PageProps<"/admin/events">) {
  const viewer = await requireStaff(eventRoles);
  const { done, error: code } = await searchParams;
  // Safety staff can cancel an event but don't approve them.
  const reviews = hasRole(viewer.roles, reviewerRoles);
  const owner = hasRole(viewer.roles, ownerOnly);
  const supabase = await createClient();
  const [queue, live, past, cities] = await Promise.all([
    reviews ? supabase.rpc("admin_events_queue") : null,
    supabase.rpc("admin_events"),
    supabase.rpc("admin_events_past"),
    supabase.from("cities").select("code, name"),
  ]);
  if (queue?.error) return <ErrorNotice>{eventError(rpcCode(queue.error))}</ErrorNotice>;
  if (live.error) return <ErrorNotice>{eventError(rpcCode(live.error))}</ErrorNotice>;
  if (past.error) return <ErrorNotice>{eventError(rpcCode(past.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);

  const events = (queue?.data ?? []) as unknown as (WaitingEvent & SentBack)[];
  const on = live.data as unknown as LiveEvent[];
  const ended = past.data as unknown as EventSummary[];
  const cityName = (cityCode: string) =>
    cities.data.find((c) => c.code === cityCode)?.name ?? cityCode;
  const notice = eventNotice(done);
  const message = eventError(code);
  const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";
  return (
    <div className="space-y-8">
      <PageHead context="Members see an event only once it is approved" title="Events" />
      {notice ? <Notice>{notice}</Notice> : null}
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      {reviews ? (
        <section aria-labelledby="waiting" className="space-y-4">
          <h2 id="waiting" className={heading}>
            Waiting for a decision
          </h2>
          {events.length === 0 ? (
            <Empty>No events are waiting. Hosts send them here before members see them.</Empty>
          ) : (
            <>
              <p className="text-sm text-ink2">
                {events.length} waiting, the longest first. Check the café, the time and the words.
              </p>
              {events.map((event) => (
                <Waiting
                  key={event.event_id}
                  event={event}
                  city={cityName(event.city_code)}
                  owner={owner}
                />
              ))}
            </>
          )}
        </section>
      ) : null}
      <section aria-labelledby="live" className="space-y-3">
        <h2 id="live" className={heading}>
          Live events
        </h2>
        {on.length === 0 ? (
          <p className="text-sm text-ink2">No approved event is coming up.</p>
        ) : (
          <ul>
            {on.map((event) => (
              <Live key={event.event_id} event={event} city={cityName(event.city_code)} owner={owner} />
            ))}
          </ul>
        )}
      </section>
      <section aria-labelledby="past" className="space-y-3">
        <h2 id="past" className={heading}>
          Past and cancelled
        </h2>
        {ended.length === 0 ? (
          <p className="text-sm text-ink2">None yet.</p>
        ) : (
          <ul>
            {ended.map((event) => (
              <li key={event.event_id} className="border-b border-hairline py-2 text-sm">
                <Link href={`/admin/events/${event.event_id}`} className={textLink}>
                  {event.title}
                </Link>{" "}
                · {endedWords(event)} · {formatDate(event.starts_at)} · {event.venue_name} ·{" "}
                {cityName(event.city_code)}
                {event.cancel_reason ? (
                  <span className="block break-words text-ink2">{event.cancel_reason}</span>
                ) : null}
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
