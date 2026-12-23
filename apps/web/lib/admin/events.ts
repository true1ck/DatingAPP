/** Words for the events staff approve (docs/api.md, section 11). */
import { errorText, type ErrorTable } from "../errors.ts";

const errors: ErrorTable = {
  not_pending:
    "That event isn't waiting any more: it was decided, taken back or cancelled, or its time has passed.",
  note_required: "Say what needs to change, in 5 to 500 characters.",
  invalid_decision: "Approve it or ask for changes.",
  partner_not_vetted: "Finish vetting this host before approving their events.",
};

export function eventError(code: unknown): string | null {
  return errorText(errors, code);
}

const notices: Record<string, string> = {
  approved: "Approved. Members in that city can see it now.",
  returned: "Sent back. The host sees your note and can send it again.",
};

export function eventNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
