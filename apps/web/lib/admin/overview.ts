/** What the staff home shows beyond the queues. */
import { hasRole, safetyRoles, type StaffRole } from "../roles.ts";
import type { Json, Setting } from "./config.ts";

/** An urgent alert is stood down only by someone who can act on it (`admin_ack_alert`). */
export function canAcknowledge(alert: { severity: string }, roles: readonly StaffRole[]): boolean {
  return alert.severity !== "p0" || hasRole([...roles], safetyRoles);
}

export function acknowledgedWords(
  alert: { acked_by: string | null },
  viewerId: string,
): string {
  return alert.acked_by === viewerId ? "acknowledged by you" : "acknowledged by a colleague";
}

const text = (value: Json | undefined) => typeof value === "string" && value.trim() !== "";
const email = (value: Json | undefined) =>
  text((value as { email?: Json } | null | undefined)?.email);

/** What has to be filled in before real people arrive. */
const launchSettings: { key: string; label: string; set: (value: Json) => boolean }[] = [
  { key: "site_url", label: "the website's address", set: text },
  { key: "support_email", label: "the support address", set: text },
  { key: "grievance_officer", label: "the grievance officer", set: email },
  { key: "privacy_contact", label: "the privacy contact", set: email },
];

export function missingSettings(config: Pick<Setting, "key" | "value">[]) {
  return launchSettings
    .filter((wanted) => config.some((c) => c.key === wanted.key && !wanted.set(c.value)))
    .map(({ key, label }) => ({ key, label }));
}
