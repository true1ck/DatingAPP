// Guests as the database gives them to a host: a first name and one initial.

import type { ReactNode } from "react";
import { Badge } from "@/components/badge";
import { formatTime } from "@/lib/format";
import { guestName } from "@/lib/partner/events";
import type { Guest } from "@/lib/rpc/partners";

export function GuestList({
  guests,
  action,
}: {
  guests: Guest[];
  /** What the host can do for one guest, such as checking them in. */
  action?: (guest: Guest) => ReactNode;
}) {
  return (
    <ul aria-label="Guest list" className="border-t border-ink">
      {guests.map((guest) => (
        <li
          key={guest.guest_ref}
          className="flex flex-wrap items-center justify-between gap-2 border-b border-hairline py-2.5"
        >
          <span className="min-w-0 break-words">
            <span className="font-medium">{guestName(guest)}</span>
            {guest.verified ? null : <span className="text-xs text-ink2"> · not verified</span>}
          </span>
          <span className="flex flex-wrap items-center justify-end gap-2 text-sm">
            {guest.checked_in_at ? (
              <Badge tone="strong">In {formatTime(guest.checked_in_at)}</Badge>
            ) : guest.status === "waitlisted" ? (
              <Badge tone="warn">Waiting list</Badge>
            ) : (
              <span className="text-xs text-ink2">Going</span>
            )}
            {action?.(guest)}
          </span>
        </li>
      ))}
    </ul>
  );
}
