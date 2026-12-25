// Other hosts' events at the caller's own places (`partner_place_events`): a
// café is told by mail too, and reads them here.

import { eventWhen } from "@/lib/events";
import { createClient } from "@/lib/supabase/server";

type PlaceEvent = {
  event_id: string;
  title: string;
  host: string;
  venue: string;
  starts_at: string;
  ends_at: string;
  capacity: number;
  /** The café closed the day it is on, or was switched off since. */
  venue_shut?: boolean;
};

export async function PlaceEvents() {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_place_events");
  // Partners without places have nothing to show; a failure must not hide the page.
  const events = error ? [] : (data as unknown as PlaceEvent[]);
  if (events.length === 0) return null;
  return (
    <section aria-labelledby="place-events" className="space-y-2">
      <h2 id="place-events" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
        Other hosts&apos; events at your place
      </h2>
      <ul>
        {events.map((event) => (
          <li key={event.event_id} className="border-b border-hairline py-2">
            <p className="font-medium break-words">
              {eventWhen(event.starts_at, event.ends_at)} · {event.venue}
            </p>
            <p className="text-sm break-words">
              “{event.title}” by {event.host}, up to {event.capacity} people.
            </p>
            {event.venue_shut ? (
              <p className="text-sm font-medium">
                It takes no new names: you closed that day, or your account was off. The host and Mila
                have been told.
              </p>
            ) : null}
          </li>
        ))}
      </ul>
      <p className="text-sm">If you have not agreed to one of these, write to us.</p>
    </section>
  );
}
