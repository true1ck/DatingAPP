import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, textLink } from "@/components/button";
import { EventPicture, Terms } from "@/components/event-facts";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { ReasonForm } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { eventError, eventNotice } from "@/lib/admin/events";
import { kindLabel } from "@/lib/admin/partners";
import { requireStaff } from "@/lib/auth";
import { supabaseEnv } from "@/lib/env";
import { rpcCode } from "@/lib/errors";
import { onPublicApi } from "@/lib/event-images";
import { ageWords, balanceWords, eventWhen, priceWords } from "@/lib/events";
import { waitingFor } from "@/lib/format";
import { hasRole, ownerOnly, reviewerRoles } from "@/lib/roles";
import type { WaitingEvent } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";
import { approveEvent, returnEvent } from "./actions";

export const metadata: Metadata = { title: "Events" };

function Waiting({
  event,
  city,
  owner,
}: {
  event: WaitingEvent;
  city: string;
  owner: boolean;
}) {
  const heading = `event-${event.event_id}`;
  const image = event.image_url ? onPublicApi(supabaseEnv().publicUrl, event.image_url) : null;
  return (
    <article aria-labelledby={heading} className="space-y-3 border-b border-ink pb-6">
      <div className="flex flex-wrap items-center gap-2">
        <Badge>Waiting {waitingFor(event.submitted_at)}</Badge>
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
      {event.description ? (
        <p className="max-w-prose text-sm break-words whitespace-pre-line">{event.description}</p>
      ) : (
        <p className="text-sm text-ink2">No description.</p>
      )}
      {image ? <EventPicture src={image} title={event.title} /> : null}
      <ActionForm action={approveEvent}>
        <input type="hidden" name="event_id" value={event.event_id} />
        <SubmitButton className={button.primary}>Approve</SubmitButton>
      </ActionForm>
      <div className="max-w-xl border-t border-hairline">
        <ReasonForm
          id={`note-${event.event_id}`}
          summary="Ask for changes"
          effect="The event goes back to the host as a draft, with your note. They can edit it and send it again."
          label="What needs to change (the host reads this)"
          confirm="Send it back"
          fields={{ event_id: event.event_id }}
          action={returnEvent}
        />
      </div>
    </article>
  );
}

export default async function EventsPage({ searchParams }: PageProps<"/admin/events">) {
  const viewer = await requireStaff(reviewerRoles);
  const { done, error: code } = await searchParams;
  const supabase = await createClient();
  const [queue, cities] = await Promise.all([
    supabase.rpc("admin_events_queue"),
    supabase.from("cities").select("code, name"),
  ]);
  if (queue.error) return <ErrorNotice>{eventError(rpcCode(queue.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);

  const events = queue.data as unknown as WaitingEvent[];
  const notice = eventNotice(done);
  const message = eventError(code);
  return (
    <div className="space-y-6">
      <PageHead context="Members see an event only once it is approved" title="Events" />
      {notice ? <Notice>{notice}</Notice> : null}
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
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
              city={cities.data.find((c) => c.code === event.city_code)?.name ?? event.city_code}
              owner={hasRole(viewer.roles, ownerOnly)}
            />
          ))}
        </>
      )}
    </div>
  );
}
