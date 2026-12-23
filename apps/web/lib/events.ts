/** How an event's time and terms read, for hosts and for staff. */
import { formatDate, formatTime, rupees } from "./format.ts";

const dayFormat = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" });
const indianDate = (iso: string) => dayFormat.format(new Date(iso));

/** "Saturday 2 January, 6:30 PM to 9:30 PM", Indian time. */
export function eventWhen(startsAt: string, endsAt: string): string {
  const from = indianDate(startsAt);
  const to = indianDate(endsAt);
  const end = from === to ? formatTime(endsAt) : `${formatDate(to)}, ${formatTime(endsAt)}`;
  return `${formatDate(from)}, ${formatTime(startsAt)} to ${end}`;
}

export function ageWords(min: number | null, max: number | null): string {
  if (min !== null && max !== null) return `${min} to ${max}`;
  if (min !== null) return `${min} and over`;
  if (max !== null) return `Up to ${max}`;
  return "Any age";
}

/** `target_women_share`: null means no balance rule. */
export function balanceWords(share: number | null): string {
  return share === null ? "No balance rule" : `${Math.round(share * 100)}% of places`;
}

export function priceWords(paise: number): string {
  return paise === 0 ? "Free" : `${rupees(paise)}, paid at the door`;
}
