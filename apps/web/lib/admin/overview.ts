/** What the staff home shows beyond the queues. */
import { hasRole, ownerOnly, safetyRoles, type StaffRole } from "../roles.ts";
import type { Json, Setting } from "./config.ts";

// Who can open the thing behind each kind of alert, so who may take it: the same
// lists as `alert_roles` in the database (0133_alert_ack_by_kind.sql).
const takers: { kinds: string[]; roles: StaffRole[] }[] = [
  {
    kinds: ["report_p0", "report_p1", "chat_scam", "checkin_missed", "checkin_help",
      "reported_has_dates", "late_refund", "erasure_held", "calls_late"],
    roles: ["owner", "safety"],
  },
  { kinds: ["support_safety"], roles: ["owner", "safety", "support"] },
  {
    kinds: ["match_run_failed", "match_run_missing", "match_run_slow", "drop_run_missing",
      "drop_not_sent", "drop_unreviewed", "review_late", "cafe_event_clash"],
    roles: ["owner", "reviewer"],
  },
  {
    kinds: ["captured_not_booked", "payment_unknown", "payment_amount_mismatch",
      "payment_event_failed", "refund_failed", "refund_mismatch", "refund_retrying",
      "refund_stuck", "export_failed", "erasure_late"],
    roles: ["owner", "support"],
  },
  // Venues, partners, settings, staff and the server: the owner's pages.
  {
    kinds: ["slots_low", "slots_none", "cafe_cannot_host", "cafe_not_told", "partner_held",
      "payments_keys_missing", "push_auth_failed", "mfa_locked", "access_change", "cron_failed",
      "cron_stale", "edge_errors", "outbox_stuck", "otp_failures", "disk_full", "backup_old",
      "host_silent", "host"],
    roles: ["owner"],
  },
];

/** The same rule as `admin_ack_alert`: taking one says "I have it". */
export function canAcknowledge(
  alert: { severity: string; kind: string },
  roles: readonly StaffRole[],
): boolean {
  const listed =
    takers.find((t) => t.kinds.includes(alert.kind))?.roles ??
    // One not listed that rings goes to whoever is on call.
    (alert.kind.startsWith("sms_") || alert.severity !== "p0" ? ownerOnly : safetyRoles);
  return hasRole(roles, listed);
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
  { key: "legal_hosting", label: "where the data is kept", set: text },
  { key: "legal_identity_provider", label: "who checks identities", set: text },
  { key: "legal_photo_provider", label: "who checks photos", set: text },
];

export function missingSettings(config: Pick<Setting, "key" | "value">[]) {
  return launchSettings
    .filter((wanted) => config.some((c) => c.key === wanted.key && !wanted.set(c.value)))
    .map(({ key, label }) => ({ key, label }));
}
