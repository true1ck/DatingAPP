"use client";

import { useActionState } from "react";
import { checkInGuest, type DoorState } from "@/app/(partner)/partner/events/[id]/door/actions";
import { guestName } from "@/lib/partner/events";
import type { Guest } from "@/lib/rpc/partners";
import { button } from "./button";
import { ResultPanel } from "./door";
import { GuestList } from "./guest-list";
import { SubmitButton } from "./submit-button";

/**
 * The guest list at the door, where someone without their ticket can be checked
 * in by name. It takes two presses, because it can't be undone.
 */
export function DoorGuests({ eventId, guests }: { eventId: string; guests: Guest[] }) {
  const [state, send] = useActionState<DoorState, FormData>(checkInGuest, {});
  return (
    <>
      <p className="text-sm">No phone or no ticket? Find their name and check them in here.</p>
      <div role="status" aria-live="assertive" aria-atomic="true">
        {state.result ? <ResultPanel result={state.result} /> : null}
      </div>
      <GuestList
        guests={guests}
        action={(guest) =>
          guest.status === "going" && !guest.checked_in_at ? (
            <details className="text-right">
              <summary className={`${button.quiet} cursor-pointer list-none`}>
                Check in<span className="sr-only"> {guestName(guest)}</span>
              </summary>
              <form action={send} className="mt-2">
                <input type="hidden" name="event_id" value={eventId} />
                <input type="hidden" name="guest_ref" value={guest.guest_ref} />
                <SubmitButton className={button.primary}>Yes, {guestName(guest)} is here</SubmitButton>
              </form>
            </details>
          ) : null
        }
      />
    </>
  );
}
