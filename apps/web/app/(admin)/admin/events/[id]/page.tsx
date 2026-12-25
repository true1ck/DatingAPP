import type { Metadata } from "next";
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { CancelEventForm } from "@/components/cancel-event-form";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { VenueShut } from "@/components/venue-shut";
import {
  endedWords,
  eventError,
  eventNotice,
  guestWords,
  type EventSummary,
  type Guest,
} from "@/lib/admin/events";
import { telUrl } from "@/lib/admin/safety";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { eventWhen } from "@/lib/events";
import { formatDateTime } from "@/lib/format";
import { eventRoles, hasRole, reviewerRoles, safetyRoles } from "@/lib/roles";
import type { WaitingEvent } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";
import { editEvent } from "../actions";

export const metadata: Metadata = { title: "Event" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

export default async function EventPage({ params, searchParams }: PageProps<"/admin/events/[id]">) {
  const viewer = await requireStaff(eventRoles);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const { done } = await searchParams;
  const supabase = await createClient();
  const [live, past] = await Promise.all([
    supabase.rpc("admin_events"),
    supabase.rpc("admin_events_past"),
  ]);
  if (live.error) return <ErrorNotice>{eventError(rpcCode(live.error))}</ErrorNotice>;
  if (past.error) return <ErrorNotice>{eventError(rpcCode(past.error))}</ErrorNotice>;
  const on = (live.data as unknown as EventSummary[]).find((e) => e.event_id === id);
  const event = on ?? (past.data as unknown as EventSummary[]).find((e) => e.event_id === id);
  if (!event) {
    // One still waiting for a decision is on the list, with everything about it.
    // An alert links here before it is approved.
    if (hasRole(viewer.roles, reviewerRoles)) {
      const queue = await supabase.rpc("admin_events_queue");
      if (queue.error) return <ErrorNotice>{eventError(rpcCode(queue.error))}</ErrorNotice>;
      const waiting = queue.data as unknown as WaitingEvent[];
      if (waiting.some((e) => e.event_id === id)) redirect(`/admin/events#event-${id}`);
    }
    notFound();
  }

  // Who is in the room is for safety staff; the words are for reviewers.
  let guests: Guest[] | null = null;
  if (hasRole(viewer.roles, safetyRoles)) {
    const listed = await supabase.rpc("admin_event_guests", { event_id: id });
    if (listed.error) return <ErrorNotice>{eventError(rpcCode(listed.error))}</ErrorNotice>;
    guests = listed.data as unknown as Guest[];
  }
  let words: { title: string; description: string | null } | null = null;
  if (on && !on.change_waiting && hasRole(viewer.roles, reviewerRoles)) {
    const found = await supabase.from("events").select("title, description").eq("id", id).maybeSingle();
    if (found.error) throw new Error(`events failed: ${found.error.code}`);
    words = found.data;
  }
  const notice = eventNotice(done);

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href="/admin/events" className={`${textLink} text-sm`}>
          Events
        </Link>
        <PageHead context={`By ${event.host.name}`} title={event.title} />
        <div className="flex flex-wrap items-center gap-2">
          {on ? <Badge tone="strong">Live</Badge> : <Badge>{endedWords(event)}</Badge>}
          {event.is_test ? <Badge>Test café</Badge> : null}
        </div>
        <p className="text-sm">
          {eventWhen(event.starts_at, event.ends_at)} · {event.venue_name} · {event.going} of{" "}
          {event.capacity} going
          {event.checked_in ? ` · ${event.checked_in} checked in` : ""}
        </p>
        {event.cancelled_at ? (
          <p className="text-sm break-words">
            Cancelled {formatDateTime(event.cancelled_at)}
            {event.cancel_reason ? `: ${event.cancel_reason}` : "."}
          </p>
        ) : null}
      </div>
      {notice ? <Notice>{notice}</Notice> : null}
      {on?.venue_shut ? <VenueShut eventId={on.event_id} /> : null}

      {guests ? (
        <section aria-labelledby="guests" className="space-y-3">
          <h2 id="guests" className={heading}>
            Guests
          </h2>
          <p className="text-xs text-ink2">Looking at this list is recorded.</p>
          {guests.length === 0 ? (
            <p className="text-sm text-ink2">Nobody has taken a place.</p>
          ) : (
            <table className="table text-sm">
              <thead>
                <tr>
                  <th scope="col">Member</th>
                  <th scope="col">Place</th>
                  <th scope="col">Phone</th>
                  <th scope="col">Checked in</th>
                </tr>
              </thead>
              <tbody>
                {guests.map((guest) => (
                  <tr key={guest.user_id}>
                    <td data-label="Member">
                      <Link href={`/admin/members/${guest.user_id}`} className={textLink}>
                        {guest.first_name || "Unnamed"}
                      </Link>
                      {[guest.age, guest.gender].filter(Boolean).length > 0
                        ? `, ${[guest.age, guest.gender].filter(Boolean).join(", ")}`
                        : ""}{" "}
                      {guest.suspended ? <Badge tone="urgent">Suspended</Badge> : null}
                    </td>
                    <td data-label="Place">{guestWords(guest.status)}</td>
                    <td data-label="Phone">
                      {guest.phone_e164 ? (
                        <a href={telUrl(guest.phone_e164)} className={textLink}>
                          {guest.phone_e164}
                        </a>
                      ) : (
                        "None"
                      )}
                    </td>
                    <td data-label="Checked in">
                      {guest.checked_in_at ? formatDateTime(guest.checked_in_at) : "No"}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
      ) : null}

      {words ? (
        <section aria-labelledby="words" className="max-w-xl space-y-3">
          <h2 id="words" className={heading}>
            Correct the words
          </h2>
          <p className="text-sm">
            Members see the change at once, and the host is mailed about it.
          </p>
          <ActionForm key={`${words.title}:${words.description ?? ""}`} action={editEvent} className="space-y-3">
            <input type="hidden" name="event_id" value={event.event_id} />
            <div>
              <label htmlFor="title" className={labelText}>
                Name
              </label>
              <input
                id="title"
                name="title"
                required
                minLength={3}
                maxLength={80}
                defaultValue={words.title}
                className={input}
              />
            </div>
            <div>
              <label htmlFor="description" className={labelText}>
                Description
              </label>
              <textarea
                id="description"
                name="description"
                maxLength={2000}
                defaultValue={words.description ?? ""}
                className={`${input} min-h-32`}
              />
            </div>
            <SubmitButton className={button.primary}>Save the words</SubmitButton>
          </ActionForm>
        </section>
      ) : on?.change_waiting ? (
        <p className="text-sm">The host has a change waiting. Decide that before editing.</p>
      ) : null}

      {on ? (
        <div className="max-w-xl [&>details]:border-b-0">
          <CancelEventForm eventId={event.event_id} />
        </div>
      ) : null}
    </div>
  );
}
