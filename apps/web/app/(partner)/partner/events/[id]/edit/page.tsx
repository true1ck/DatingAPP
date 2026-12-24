import type { Metadata } from "next";
import Link from "next/link";
import { button, textLink } from "@/components/button";
import { EventForm } from "@/components/event-form";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { requirePartner } from "@/lib/auth";
import { supabaseEnv } from "@/lib/env";
import { eventImageUrl } from "@/lib/event-images";
import { findEvent, getVenues } from "@/lib/partner/data";
import {
  DEFAULT_MIN_AGE,
  draftOf,
  isEditable,
  needsChanges,
  partnerEventError,
} from "@/lib/partner/events";
import { getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = { title: "Edit event" };

export default async function EditEventPage({
  params,
  searchParams,
}: PageProps<"/partner/events/[id]/edit">) {
  await requirePartner();
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const event = await findEvent(id);
  const back = event ? `/partner/events/${event.event_id}` : "/partner/events";
  if (!event || !isEditable(event)) {
    return (
      <div className="space-y-6">
        <PageHead title="Edit event" />
        <Empty>{partnerEventError(event ? "not_editable" : "not_found")}</Empty>
        <Link href={back} className={button.quiet}>
          Back
        </Link>
      </div>
    );
  }
  const [venues, config] = await Promise.all([getVenues(), getPublicConfig()]);
  const message = partnerEventError(query.error);
  const picture = draftOf(event).image_path;
  return (
    <div className="space-y-6">
      <PageHead
        context={
          <Link href={back} className={textLink}>
            Back to the event
          </Link>
        }
        title="Edit event"
      />
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      {needsChanges(event) ? (
        <p className="max-w-xl border-y border-t-danger border-b-hairline py-3 text-sm break-words">
          <span className="font-medium">What to change: </span>
          {event.review_note}
        </p>
      ) : null}
      <EventForm
        event={event}
        venues={venues}
        minAge={config?.min_join_age ?? DEFAULT_MIN_AGE}
        photo={picture ? eventImageUrl(supabaseEnv().publicUrl, picture) : null}
      />
    </div>
  );
}
