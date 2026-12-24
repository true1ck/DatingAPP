import Link from "next/link";
import { Badge } from "@/components/badge";
import { textLink } from "@/components/button";
import { eventWhen } from "@/lib/events";
import { changeState, eventState } from "@/lib/partner/events";
import type { PartnerEvent } from "@/lib/rpc/partners";

/** A host's events, one row each. */
export function EventList({ events }: { events: PartnerEvent[] }) {
  return (
    <ul className="border-t border-ink">
      {events.map((event) => {
        const state = eventState(event);
        const change = changeState(event);
        const { going, checked_in: here, waitlisted } = event.counts;
        return (
          <li
            key={event.event_id}
            className="flex flex-col gap-2 border-b border-hairline py-3 wide:flex-row wide:items-center wide:justify-between"
          >
            <div className="min-w-0">
              <Link
                href={`/partner/events/${event.event_id}`}
                className={`${textLink} font-medium break-words`}
              >
                {event.title}
              </Link>
              <p className="text-xs text-ink2">
                {eventWhen(event.starts_at, event.ends_at)}
                {event.venue_name ? ` · ${event.venue_name}` : ""}
              </p>
            </div>
            <div className="flex shrink-0 flex-wrap items-center gap-3 text-sm">
              {event.status === "live" ? (
                <span className="tabular-nums">
                  {going} of {event.capacity} going
                  {waitlisted > 0 ? `, ${waitlisted} waiting` : ""}
                </span>
              ) : null}
              {event.status === "past" ? <span className="tabular-nums">{here} came</span> : null}
              <Badge tone={state.tone}>{state.label}</Badge>
              {change ? <Badge tone={change.tone}>{change.label}</Badge> : null}
            </div>
          </li>
        );
      })}
    </ul>
  );
}
