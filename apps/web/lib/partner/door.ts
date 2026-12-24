/** Check-in at the door: what a ticket is, and what each answer means. */
import { formatTime } from "../format.ts";
import type { CheckedIn } from "../rpc/partners.ts";
import { guestName } from "./events.ts";

/**
 * A ticket code is 6 characters, in either case; older ones are 12 and case
 * matters. The QR holds the bare code. Only spaces typed by hand are dropped:
 * the database settles capitals and dashes. Anything that can't be a code is
 * null, so that a passing QR (a poster, a payment code) is not sent.
 */
export function ticketCode(value: string): string | null {
  const code = value.replace(/\s+/g, "");
  return /^[A-Za-z0-9_-]{6,64}$/.test(code) ? code : null;
}

export type DoorResult =
  | { kind: "in"; title: string; detail: string }
  | { kind: "already"; title: string; detail: string }
  /** A typed code stays in the box, to put right or try again. */
  | { kind: "refused"; title: string; detail: string };

export function admitted(guest: CheckedIn): DoorResult {
  const name = guestName(guest);
  const at = formatTime(guest.checked_in_at);
  return guest.already
    ? { kind: "already", title: `Already in at ${at}`, detail: `${name} has been checked in.` }
    : { kind: "in", title: `${name} is in`, detail: `Checked in at ${at}.` };
}

const refusals: Record<string, { title: string; detail: string }> = {
  ticket_invalid: {
    title: "Not a valid ticket",
    detail:
      "Check the code, or find them by name below. People on the waiting list can't come in.",
  },
  wrong_event: { title: "Wrong event", detail: "That ticket is for another of your events." },
  not_open: {
    title: "Check-in is closed",
    detail: "It opens two hours before the start and closes at the end.",
  },
  not_found: { title: "No such event", detail: "Go back to your events and open check-in again." },
  not_allowed: { title: "Signed out", detail: "Sign in with your partner account again." },
  offline: {
    title: "No connection",
    detail: "Check-in needs the internet. The code is in the box: press Check in once you're back online.",
  },
  unreadable: {
    title: "That isn't a ticket code",
    detail: "Type the code shown under the QR on their ticket, or find them by name below.",
  },
  server: { title: "That didn't work", detail: "Try again." },
};

export function refused(code: string): DoorResult {
  const words = Object.hasOwn(refusals, code) ? refusals[code]! : refusals.server!;
  return { kind: "refused", ...words };
}

/**
 * The camera sees the same ticket many times a second. A code is sent when it
 * first appears, and again only after it has been out of view for a while.
 */
export const AGAIN_AFTER_MS = 4000;

export function freshScan(seen: Map<string, number>, code: string, now: number): boolean {
  const last = seen.get(code);
  seen.set(code, now);
  return last === undefined || now - last > AGAIN_AFTER_MS;
}

/** Checking someone in from the list answers differently from a ticket. */
export function refusedGuest(code: string): DoorResult {
  if (code === "not_found") {
    return {
      kind: "refused",
      title: "Not on the list",
      detail: "The list may have changed. Look for them again.",
    };
  }
  if (code === "ticket_invalid") {
    return { kind: "refused", title: "No place", detail: "They no longer have a place at this event." };
  }
  return refused(code);
}

/** The guests whose name has what was typed, for finding one in a long list. */
export function findGuests<G extends { first_name: string; initial: string | null }>(
  guests: G[],
  typed: string,
): G[] {
  const wanted = typed.trim().toLowerCase();
  if (!wanted) return guests;
  return guests.filter((guest) => guestName(guest).toLowerCase().includes(wanted));
}
