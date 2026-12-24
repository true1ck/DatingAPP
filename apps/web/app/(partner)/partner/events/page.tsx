import type { Metadata } from "next";
import Link from "next/link";
import { button } from "@/components/button";
import { EventList } from "@/components/event-list";
import { Empty } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { Standing } from "@/components/standing";
import { requirePartner } from "@/lib/auth";
import { getEvents } from "@/lib/partner/data";
import { groupEvents } from "@/lib/partner/events";

export const metadata: Metadata = { title: "Events" };

export default async function EventsPage() {
  await requirePartner();
  const groups = groupEvents(await getEvents());
  return (
    <div className="space-y-8">
      <PageHead
        context="Your events in the app"
        title="Events"
        actions={
          <Link href="/partner/events/new" className={button.primary}>
            New event
          </Link>
        }
      />
      <Standing />
      {groups.length === 0 ? (
        <Empty>No events yet. Make one: we look at each before members see it.</Empty>
      ) : (
        groups.map((group) => (
          <section key={group.key} aria-labelledby={`group-${group.key}`}>
            <h2 id={`group-${group.key}`} className="mb-2 font-serif text-[28px] leading-tight">
              {group.title}
            </h2>
            <EventList events={group.events} />
          </section>
        ))
      )}
    </div>
  );
}
