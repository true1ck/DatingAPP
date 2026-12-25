/** Partners: words, the details form and the vetting checklist (docs/api.md, section 11). */
import { errorText, type ErrorTable } from "../errors.ts";
import { formatDate } from "../format.ts";
import type { AdminPartner, PartnerKind } from "../rpc/partners.ts";

export const partnerKinds: { kind: PartnerKind; label: string }[] = [
  { kind: "event_host", label: "Event host" },
  { kind: "run_club", label: "Run club" },
  { kind: "matchmaker", label: "Matchmaker" },
  { kind: "cafe", label: "Café" },
  { kind: "community", label: "Community" },
];

export function kindLabel(kind: string): string {
  return partnerKinds.find((k) => k.kind === kind)?.label ?? kind;
}

/** All four have to be done before a partner is live. */
export const vettingChecks = [
  { key: "video_call", label: "We have met them on a video call" },
  { key: "two_references", label: "Two references checked" },
  { key: "venue_permission", label: "Their venue has given permission" },
  { key: "code_of_conduct", label: "They have signed the code of conduct" },
] as const;

export type PartnerState = { label: string; tone: "urgent" | "warn" | "quiet" | "strong" };

export function partnerState(
  partner: Pick<AdminPartner, "is_active" | "held" | "live">,
): PartnerState {
  if (!partner.is_active) return { label: "Switched off", tone: "quiet" };
  if (partner.held) return { label: "Hidden by a report", tone: "urgent" };
  if (partner.live) return { label: "Live", tone: "strong" };
  return { label: "Not vetted", tone: "warn" };
}

/** What switching a partner off does to the cafés it runs, before it is done. */
export function switchOffCafeWords(cafes: AdminPartner["cafes"]): string[] {
  return cafes.flatMap((c) => {
    const events = (c.other_events ?? []).map(
      (e) =>
        `“${e.title}” by ${e.host} (${formatDate(e.starts_at)}) is at ${c.name}: it takes no new names, its host is mailed and you get an alert to cancel it or let it go on.`,
    );
    if (!c.is_active && c.booked_dates === 0) return events;
    const closed = c.is_active
      ? `${c.name} is closed with them: no new first dates are offered there.`
      : `${c.name} is already closed.`;
    if (c.booked_dates === 0) return [closed, ...events];
    const booked = c.booked_dates === 1 ? "1 first date booked there stays" : `${c.booked_dates} first dates booked there stay`;
    return [
      `${closed} ${booked} booked, and they can no longer see it: cancel under Venues any that can't go ahead.`,
      ...events,
    ];
  });
}

/** "25%" from 2500; "12.5%" from 1250. */
export function sharePercent(bps: number): string {
  return `${bps / 100}%`;
}

export type PartnerFields = {
  id?: string;
  name: string;
  kind: string;
  city_code: string;
  contact_email: string;
  share_bps: number;
  share_months: number;
};

const text = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

/** What the details form holds, and the fields that can be told apart as wrong here. */
export function partnerFields(data: FormData): { fields: PartnerFields; wrong: string[] } {
  const id = text(data, "id");
  const percent = text(data, "share_percent");
  const months = text(data, "share_months");
  const fields: PartnerFields = {
    ...(id ? { id } : {}),
    name: text(data, "name"),
    kind: text(data, "kind"),
    city_code: text(data, "city_code"),
    contact_email: text(data, "contact_email"),
    share_bps: /^\d{1,2}(\.\d{1,2})?$/.test(percent) ? Math.round(Number(percent) * 100) : -1,
    share_months: /^\d{1,2}$/.test(months) ? Number(months) : -1,
  };
  const wrong = [
    fields.name.length < 1 || fields.name.length > 80 ? "name" : null,
    partnerKinds.some((k) => k.kind === fields.kind) ? null : "kind",
    fields.city_code ? null : "city_code",
    /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(fields.contact_email) ? null : "contact_email",
    fields.share_bps < 0 || fields.share_bps > 5000 ? "share_bps" : null,
    fields.share_months < 0 || fields.share_months > 36 ? "share_months" : null,
  ].filter((f) => f !== null);
  return { fields, wrong };
}

const FIELD_HELP: Readonly<Record<string, string>> = {
  name: "Name: 1 to 80 characters.",
  kind: "Kind: pick one from the list.",
  city_code: "City: pick one from the list.",
  contact_email: "Contact email: a full email address.",
  share_bps: "Share: 0 to 50 percent.",
  share_months: "Months: 0 to 36.",
};

/** The database names `share_bps`; the form's input is the percent. */
export function partnerProblems(fields: string[]): { problems: string[]; inputs: string[] } {
  const unique = [...new Set(fields)];
  return {
    problems: unique.map((f) => (Object.hasOwn(FIELD_HELP, f) ? FIELD_HELP[f]! : f)),
    inputs: unique.map((f) => (f === "share_bps" ? "share_percent" : f)),
  };
}

const errors: ErrorTable = {
  invalid_partner: "Check what you entered.",
  not_found: "That partner no longer exists.",
};

export function partnerError(code: unknown): string | null {
  return errorText(errors, code);
}

const inviteErrors: ErrorTable = {
  invalid_email: "Enter a full email address.",
  invalid_request: "That invitation couldn't be made. Reload the page and try again.",
  already_member:
    "That address belongs to a member, or they already have access and have signed in. Use a work address, or remove them first to send a new link.",
  site_url_missing: "The website's address isn't set (site_url), so no link can be made.",
  not_found: "This partner is switched off. Switch them on before inviting anyone.",
  other_partner:
    "That address already opens another partner's dashboard. Remove it there first.",
};

export function partnerInviteError(code: unknown): string | null {
  return errorText(inviteErrors, code);
}

const notices: Record<string, string> = {
  created: "Partner added. Vet them, then invite the people who will use the dashboard.",
  saved: "Saved.",
  vetted: "Vetting recorded. The partner is live.",
  unvetted: "Vetting recorded. They stay hidden until all four checks are done.",
  removed: "Removed. They can no longer open the dashboard.",
  off: "Switched off. Their coming events are cancelled and guests have been told, and their cafés are closed.",
  on: "Switched on again. Any café of theirs stays closed until you open it under Venues, and another host's event there stays held until you let it take names again.",
};

export function partnerNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
