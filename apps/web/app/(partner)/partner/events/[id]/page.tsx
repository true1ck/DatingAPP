import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { BalanceLine } from "@/components/balance-line";
import { button, input, textLink } from "@/components/button";
import { CodeShare } from "@/components/code-share";
import { EventPicture, Terms } from "@/components/event-facts";
import { Figures } from "@/components/figures";
import { GuestList } from "@/components/guest-list";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { Standing } from "@/components/standing";
import { SubmitButton } from "@/components/submit-button";
import { requirePartner } from "@/lib/auth";
import { supabaseEnv } from "@/lib/env";
import { rpcCode } from "@/lib/errors";
import { eventImageUrl } from "@/lib/event-images";
import { ageWords, balanceWords, eventWhen, priceWords } from "@/lib/events";
import { getCodes, findEvent } from "@/lib/partner/data";
import {
  changedTerms,
  changeState,
  doorState,
  eventState,
  isCancellable,
  isEditable,
  needsChanges,
  partnerEventError,
  partnerEventNotice,
  picksWords,
  splitWords,
} from "@/lib/partner/events";
import type { Guest, PartnerEvent } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";
import { makeEventCode } from "../../codes/actions";
import { cancelEvent, dropChange, sendEvent } from "../actions";

export const metadata: Metadata = { title: "Event" };

// No rule under it: the figures and the lists below draw their own.
const heading = "font-serif text-[28px] leading-tight";

function Back() {
  return (
    <Link href="/partner/events" className={textLink}>
      All events
    </Link>
  );
}

/** Invite links for this event, and making one. */
async function EventCodes({ event }: { event: PartnerEvent }) {
  const codes = (await getCodes()).filter((code) => code.event_id === event.event_id);
  return (
    <section aria-labelledby="invite" className="space-y-3">
      <h2 id="invite" className={heading}>
        Invite link
      </h2>
      <p className="max-w-prose text-sm">
        Share it with people who aren&apos;t on Mila yet. Members who join through it count as yours.
        Members already in the app find the event there once it is live.
      </p>
      {codes.map((code) => (
        <CodeShare key={code.code} code={code} />
      ))}
      {codes.some((code) => code.is_active) ? null : (
        <ActionForm action={makeEventCode}>
          <input type="hidden" name="event_id" value={event.event_id} />
          <SubmitButton className={button.quiet}>Make an invite link</SubmitButton>
        </ActionForm>
      )}
    </section>
  );
}

/** The change to a live event that members don't see yet. */
function Change({ event }: { event: PartnerEvent }) {
  const state = changeState(event);
  if (!state || !event.change) return null;
  const draft = event.change.status === "draft";
  return (
    <section aria-labelledby="change" className="max-w-xl space-y-3 border-y border-ink py-4">
      <h2 id="change" className={heading}>
        Your change
      </h2>
      <p className="flex flex-wrap items-center gap-2 text-sm">
        <Badge tone={state.tone}>{state.label}</Badge>
        <span>Members see the event as it was.</span>
      </p>
      {needsChanges(event) ? (
        <p className="border-y border-t-danger border-b-hairline py-3 text-sm break-words">
          <span className="font-medium">What to change: </span>
          {event.review_note}
        </p>
      ) : null}
      <Terms items={changedTerms(event)} />
      <div className="flex flex-wrap items-start gap-2">
        {draft ? (
          <ActionForm action={sendEvent}>
            <input type="hidden" name="event_id" value={event.event_id} />
            <SubmitButton className={button.primary}>Send the change for approval</SubmitButton>
          </ActionForm>
        ) : null}
        <ActionForm action={dropChange}>
          <input type="hidden" name="event_id" value={event.event_id} />
          <SubmitButton className={button.quiet}>Drop this change</SubmitButton>
        </ActionForm>
      </div>
    </section>
  );
}

function Cancel({ event }: { event: PartnerEvent }) {
  return (
    <div className="max-w-xl border-t border-ink">
      <ActionForm action={cancelEvent} summary="Cancel this event" danger>
        <input type="hidden" name="event_id" value={event.event_id} />
        <p className="text-sm">
          {event.status === "live"
            ? "Everyone with a place or on the waiting list is told it's off (by text if a notification can't reach them), and its invite links stop working. It can't be undone."
            : "It hasn't been approved, so nobody is told. It can't be undone."}
        </p>
        <div>
          <label htmlFor="reason" className="mb-1 block text-xs font-medium text-ink2">
            Why it is cancelled (kept in the record)
          </label>
          <input id="reason" name="reason" required minLength={3} maxLength={300} className={input} />
        </div>
        <SubmitButton className={button.danger}>Cancel the event</SubmitButton>
      </ActionForm>
    </div>
  );
}

export default async function EventPage({
  params,
  searchParams,
}: PageProps<"/partner/events/[id]">) {
  await requirePartner();
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const event = await findEvent(id);
  if (!event) {
    return (
      <div className="space-y-6">
        <PageHead context={<Back />} title="Event" />
        <Empty>{partnerEventError("not_found")}</Empty>
      </div>
    );
  }

  const supabase = await createClient();
  const listed = await supabase.rpc("partner_guest_list", { event_id: event.event_id });
  if (listed.error) throw new Error(`partner_guest_list failed: ${rpcCode(listed.error)}`);
  const guests = listed.data as unknown as Guest[];

  const state = eventState(event);
  const door = doorState(event);
  const notice = partnerEventNotice(query.done);
  const message = partnerEventError(query.error);
  const running = event.status === "live" || event.status === "past";
  const photo = event.image_path
    ? eventImageUrl(supabaseEnv().publicUrl, event.image_path)
    : null;

  return (
    <div className="space-y-8">
      <PageHead
        context={<Back />}
        title={<span className="break-words">{event.title}</span>}
        actions={
          <>
            {isEditable(event) ? (
              <Link href={`/partner/events/${event.event_id}/edit`} className={button.quiet}>
                Edit
              </Link>
            ) : null}
            {event.status === "live" && door.state !== "over" ? (
              <Link href={`/partner/events/${event.event_id}/door`} className={button.primary}>
                Open check-in
              </Link>
            ) : null}
          </>
        }
      />
      {notice ? <Notice>{notice}</Notice> : null}
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      <Standing />
      <div className="space-y-2">
        <p className="flex flex-wrap items-center gap-2 text-sm">
          <Badge tone={state.tone}>{state.label}</Badge>
          {event.status === "waiting_approval" ? <span>Members can&apos;t see it yet.</span> : null}
        </p>
        {event.venue_shut ? (
          <p className="max-w-prose border-y border-t-danger border-b-hairline py-3 text-sm break-words">
            <span className="font-medium">The café isn&apos;t taking events that day.</span>{" "}
            {event.status === "live"
              ? "Your event takes no new names for now. Move it to another café or day, or cancel it, and tell us which."
              : "We can't approve your event there as it is. Choose another café or day, or write to us if the café has agreed."}
          </p>
        ) : null}
        {event.status === "draft" && needsChanges(event) ? (
          <p className="max-w-prose border-y border-t-danger border-b-hairline py-3 text-sm break-words">
            <span className="font-medium">What to change: </span>
            {event.review_note}
          </p>
        ) : null}
        {event.status === "draft" ? (
          <ActionForm action={sendEvent}>
            <input type="hidden" name="event_id" value={event.event_id} />
            <SubmitButton className={button.primary}>Send for approval</SubmitButton>
          </ActionForm>
        ) : null}
      </div>

      <Change event={event} />

      <Terms
        items={[
          ["When", eventWhen(event.starts_at, event.ends_at)],
          ["Where", event.venue_name ?? "No café chosen yet"],
          ["Places", String(event.capacity)],
          ["Ages", ageWords(event.age_min, event.age_max)],
          ["Kept for women", balanceWords(event.target_women_share)],
          ["Price", priceWords(event.price_paise)],
        ]}
      />
      {event.description ? (
        <p className="max-w-prose text-sm break-words whitespace-pre-line">{event.description}</p>
      ) : null}
      {photo ? <EventPicture src={photo} title={event.title} /> : null}

      {running ? (
        <section aria-labelledby="numbers" className="space-y-3">
          <h2 id="numbers" className={heading}>
            Numbers
          </h2>
          <Figures
            items={[
              { value: event.counts.going, label: `going, of ${event.capacity}` },
              { value: event.counts.waitlisted, label: "waiting for a place" },
              { value: event.counts.checked_in, label: "checked in" },
            ]}
          />
          <BalanceLine counts={event.counts} capacity={event.capacity} />
          <Terms
            items={[
              ["Women and men", splitWords(event.counts)],
              ["Picks", picksWords(event.picks)],
            ]}
          />
        </section>
      ) : null}

      {event.status === "live" || event.status === "waiting_approval" || event.status === "draft" ? (
        <EventCodes event={event} />
      ) : null}

      {running || guests.length > 0 ? (
        <section aria-labelledby="guests" className="space-y-3">
          <h2 id="guests" className={heading}>
            Guests
          </h2>
          {guests.length === 0 ? (
            <Empty>Nobody has taken a place yet.</Empty>
          ) : (
            <GuestList guests={guests} />
          )}
        </section>
      ) : null}

      {isCancellable(event) ? <Cancel event={event} /> : null}
    </div>
  );
}
