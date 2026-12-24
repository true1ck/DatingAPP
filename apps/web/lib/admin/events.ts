/** Words for the events staff approve (docs/api.md, section 11). */
import { errorText, type ErrorTable } from "../errors.ts";

const errors: ErrorTable = {
  not_pending:
    "That event isn't waiting any more: it was decided, taken back or cancelled, or its time has passed.",
  note_required: "Say what needs to change, in 5 to 500 characters.",
  invalid_decision: "Approve it or ask for changes.",
  partner_not_vetted: "Finish vetting this host before approving their events.",
  not_editable: "Only a live event that hasn't ended can be cancelled.",
  reason_required: "Say why, in 3 to 300 characters. The host reads it.",
};

export function eventError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Record<string, string> = {
  approved: "Approved. Members in that city can see it now.",
  returned: "Sent back. The host sees your note and can send it again.",
  change_approved:
    "Change approved. Members see it now, and guests are told if the time, place or price moved.",
  change_refused: "Change refused. The event stays as members see it, and the host reads your note.",
  cancelled: "Event cancelled. The guests and the host are told.",
};

export function eventNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}

const fields: Record<string, string> = {
  title: "name",
  description: "description",
  venue_id: "café",
  starts_at: "start time",
  ends_at: "end time",
  capacity: "places",
  age_min: "youngest age",
  age_max: "oldest age",
  target_women_share: "places kept for women",
  price_paise: "price",
  image_path: "picture",
};

/** "name and start time", from the column names a change differs in. */
export function changedWords(changed: string[] | null): string {
  const names = (changed ?? []).filter((c) => Object.hasOwn(fields, c)).map((c) => fields[c]!);
  if (names.length === 0) return "nothing members would see";
  const last = names.pop()!;
  return names.length > 0 ? `${names.join(", ")} and ${last}` : last;
}
