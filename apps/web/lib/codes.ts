import { formatDate, formatTime } from "./format.ts";

/** Codes as `normalize_code` in the database stores them. */
export function normalizeCode(value: string): string | null {
  const code = value.replace(/[\s-]/g, "").toUpperCase();
  return /^[A-Z0-9]{4,20}$/.test(code) ? code : null;
}

export type CodeKind = "invite" | "partner" | "event";

/** What a poster would say about the event behind a code. */
export type CodeEvent = { title: string; startsAt: string; venue?: string; area?: string };

export type CodeAnswer =
  | { state: "valid"; kind: CodeKind; cityCode: string; host?: string; event?: CodeEvent }
  /** The event behind the code was called off: its poster is still up somewhere. */
  | { state: "cancelled"; title?: string; startsAt: string }
  /** Unknown, used, expired or for a closed city: the page says the same. */
  | { state: "invalid" }
  | { state: "unavailable" };

/** Database answers that mean "this code won't do". */
export const BAD_CODE_ERRORS = ["code_invalid", "code_used", "code_expired", "city_closed"];

/** What a refusal from `check_code` means to the page. */
export function refusedCode(error: {
  message: string;
  cancelled_event?: { title?: string; starts_at?: string };
}): CodeAnswer {
  const event = error.cancelled_event;
  if (event?.starts_at) {
    return { state: "cancelled", title: event.title, startsAt: event.starts_at };
  }
  return { state: BAD_CODE_ERRORS.includes(error.message) ? "invalid" : "unavailable" };
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value: string): boolean {
  return UUID.test(value);
}

export const WHAT_MILA_IS =
  "Mila is a dating app for people 21 and over: one or two introductions a week, and a first date at a café.";

/** "Saturday 2 January, 6:30 PM · Third Wave, Indiranagar" */
export function whenAndWhere(event: CodeEvent): string {
  const place = [event.venue, event.area].filter(Boolean).join(", ");
  const when = `${formatDate(event.startsAt)}, ${formatTime(event.startsAt)}`;
  return place ? `${when} · ${place}` : when;
}

/**
 * The heading and the line a shared link's preview shows. A partner's code
 * names the partner; a member's own invite names nobody.
 */
export function inviteWords(answer: CodeAnswer): { title: string; description: string } {
  if (answer.state === "cancelled") {
    return { title: "This event was cancelled", description: WHAT_MILA_IS };
  }
  if (answer.state !== "valid") return { title: "Invite", description: WHAT_MILA_IS };
  const { kind, host, event } = answer;
  const title =
    kind === "invite"
      ? "A Mila member invites you"
      : host
        ? `${host} invites you to ${kind === "event" && event ? "an event" : "Mila"}`
        : kind === "event"
          ? "Your event invite"
          : "You're invited to Mila";
  const about = event ? `${event.title}, ${whenAndWhere(event)}. ` : "";
  return { title, description: `${about}${WHAT_MILA_IS}` };
}
