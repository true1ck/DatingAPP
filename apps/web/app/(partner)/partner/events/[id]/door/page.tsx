import type { Metadata } from "next";
import Link from "next/link";
import { AutoRefresh } from "@/components/auto-refresh";
import { textLink } from "@/components/button";
import { Door } from "@/components/door";
import { DoorGuests } from "@/components/door-guests";
import { Empty } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { requirePartner } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { eventWhen } from "@/lib/events";
import { findEvent } from "@/lib/partner/data";
import { doorState, partnerEventError } from "@/lib/partner/events";
import type { Guest, PartnerEvent } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Check-in" };

async function Open({ event }: { event: PartnerEvent }) {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_guest_list", { event_id: event.event_id });
  if (error) throw new Error(`partner_guest_list failed: ${rpcCode(error)}`);
  const guests = data as unknown as Guest[];
  const here = guests.filter((g) => g.checked_in_at).length;
  const going = guests.filter((g) => g.status === "going").length;
  return (
    <>
      <Door eventId={event.event_id} />
      <section aria-labelledby="guests" className="space-y-2">
        <h2 id="guests" className="font-serif text-[28px] leading-tight">
          {here} of {going} in
        </h2>
        {guests.length === 0 ? (
          <Empty>Nobody has taken a place.</Empty>
        ) : (
          <DoorGuests eventId={event.event_id} guests={guests} />
        )}
      </section>
    </>
  );
}

export default async function DoorPage({ params }: PageProps<"/partner/events/[id]/door">) {
  await requirePartner();
  const { id } = await params;
  const event = await findEvent(id);
  if (!event) {
    return (
      <div className="space-y-6">
        <PageHead title="Check-in" />
        <Empty>{partnerEventError("not_found")}</Empty>
        <Link href="/partner/events" className={textLink}>
          All events
        </Link>
      </div>
    );
  }
  const door = doorState(event);
  return (
    <div className="max-w-md space-y-6">
      {/* Keeps the list in step with other phones at the door, and opens the door on time. */}
      {door.state === "open" || door.state === "early" ? <AutoRefresh seconds={20} /> : null}
      <PageHead
        context={
          <Link href={`/partner/events/${event.event_id}`} className={textLink}>
            Back to the event
          </Link>
        }
        title="Check-in"
      />
      <p className="text-sm break-words">
        <span className="font-medium">{event.title}</span>
        <br />
        {eventWhen(event.starts_at, event.ends_at)}
      </p>
      {door.state === "open" ? (
        <Open event={event} />
      ) : (
        <Empty>
          {door.state === "early"
            ? `Check-in opens at ${door.opens}, two hours before the start.`
            : door.state === "over"
              ? "This event is over, so check-in is closed."
              : "Check-in works once an event is approved and not cancelled."}
        </Empty>
      )}
    </div>
  );
}
