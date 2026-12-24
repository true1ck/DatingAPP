"use client";

import { useState, useSyncExternalStore } from "react";
import { findGuests } from "@/lib/partner/door";
import { guestName } from "@/lib/partner/events";
import type { Guest } from "@/lib/rpc/partners";
import { button, input } from "./button";
import { GuestList } from "./guest-list";
import { SubmitButton } from "./submit-button";

/** A list this long is quicker to search than to read down. */
const SEARCH_FROM = 6;

const never = () => () => {};

/**
 * The guest list at the door, where someone without their ticket can be checked
 * in by name. It takes two presses, because it can't be undone.
 */
export function DoorGuests({
  eventId,
  guests,
  action,
}: {
  eventId: string;
  guests: Guest[];
  action: (data: FormData) => void;
}) {
  // Searching needs scripts, so the box is only there when they run.
  const scripted = useSyncExternalStore(
    never,
    () => true,
    () => false,
  );
  const [typed, setTyped] = useState("");
  const shown = findGuests(guests, typed);
  return (
    <>
      <p className="text-sm">No phone or no ticket? Find their name and check them in here.</p>
      {scripted && guests.length >= SEARCH_FROM ? (
        <div>
          <label htmlFor="find-guest" className="mb-1 block text-xs font-medium text-ink2">
            Find a guest by name
          </label>
          <input
            id="find-guest"
            type="search"
            autoComplete="off"
            value={typed}
            onChange={(event) => setTyped(event.target.value)}
            className={`${input} w-full`}
          />
        </div>
      ) : null}
      {shown.length === 0 ? (
        <p className="text-sm">Nobody on the list by that name.</p>
      ) : (
        <GuestList
          guests={shown}
          action={(guest) =>
            guest.status === "going" && !guest.checked_in_at ? (
              <details className="text-right">
                <summary className={`${button.quiet} cursor-pointer list-none`}>
                  Check in<span className="sr-only"> {guestName(guest)}</span>
                </summary>
                <form action={action} className="mt-2">
                  <input type="hidden" name="event_id" value={eventId} />
                  <input type="hidden" name="guest_ref" value={guest.guest_ref} />
                  <SubmitButton className={button.primary}>
                    Yes, {guestName(guest)} is here
                  </SubmitButton>
                </form>
              </details>
            ) : null
          }
        />
      )}
    </>
  );
}
