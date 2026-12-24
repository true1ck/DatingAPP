import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { EventForm } from "@/components/event-form";
import { PageHead } from "@/components/page-head";
import { requirePartner } from "@/lib/auth";
import { getVenues } from "@/lib/partner/data";
import { DEFAULT_MIN_AGE } from "@/lib/partner/events";
import { getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = { title: "New event" };

export default async function NewEventPage() {
  await requirePartner();
  const [venues, config] = await Promise.all([getVenues(), getPublicConfig()]);
  return (
    <div className="space-y-6">
      <PageHead
        context={
          <Link href="/partner/events" className={textLink}>
            All events
          </Link>
        }
        title="New event"
      />
      <p className="max-w-prose text-sm">
        We look at every event before members see it. You can save a draft and add the picture or
        café later. A café run by someone else is told when we approve your event, so agree it with
        them first.
      </p>
      <EventForm venues={venues} minAge={config?.min_join_age ?? DEFAULT_MIN_AGE} />
    </div>
  );
}
