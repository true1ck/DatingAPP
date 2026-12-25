/** The page an open alert is about, for those who may open it. */
import { paymentsPath } from "./payments.ts";
import {
  hasRole,
  moneyRoles,
  ownerOnly,
  privacyRoles,
  reviewerRoles,
  safetyRoles,
  supportRoles,
  type StaffRole,
} from "../roles.ts";

export type AlertLink = { href: string; label: string };

export function alertLink(
  alert: { kind: string; context: unknown },
  roles: readonly StaffRole[],
): AlertLink | null {
  const context = (alert.context ?? {}) as {
    report_id?: unknown;
    checkin_id?: unknown;
    partner_id?: unknown;
    payment_id?: unknown;
    city_code?: unknown;
    venue_id?: unknown;
    slot_id?: unknown;
    event_id?: unknown;
  };
  const may = (allowed: readonly StaffRole[]) => hasRole([...roles], allowed);
  if (may(safetyRoles)) {
    if (typeof context.checkin_id === "string") {
      return { href: `/admin/safety/checkin/${context.checkin_id}`, label: "Open incident" };
    }
    if (typeof context.report_id === "string") {
      return { href: `/admin/safety/${context.report_id}`, label: "Open report" };
    }
  }
  if (typeof context.partner_id === "string" && may(ownerOnly)) {
    return { href: `/admin/partners/${context.partner_id}`, label: "Open partner" };
  }
  if (typeof context.payment_id === "string" && may(moneyRoles)) {
    // A refund still being retried is not yet in the list of problems.
    const view =
      alert.kind === "refund_retrying" || alert.kind === "refund_mismatch" ? "all" : "problem";
    return { href: paymentsPath(view), label: "Open payments" };
  }
  if (alert.kind === "cafe_not_told" && typeof context.venue_id === "string") {
    return may(ownerOnly)
      ? { href: `/admin/venues/${context.venue_id}`, label: "Open café" }
      : null;
  }
  if (alert.kind === "cafe_cannot_host" && typeof context.venue_id === "string") {
    // The time's own panel has the café's reason and whose dates were on it.
    return may(ownerOnly) && typeof context.slot_id === "string"
      ? {
          href: `/admin/venues/${context.venue_id}?slot=${context.slot_id}#time`,
          label: "See what was cancelled",
        }
      : null;
  }
  switch (alert.kind) {
    case "cafe_event_clash":
      return may(reviewerRoles) && typeof context.event_id === "string"
        ? { href: `/admin/events/${context.event_id}`, label: "Open event" }
        : null;
    case "mfa_locked":
    case "access_review_due":
      return may(ownerOnly) ? { href: "/admin/staff", label: "Open staff" } : null;
    case "support_safety":
      return may(supportRoles)
        ? { href: "/admin/support?show=safety", label: "Open support" }
        : null;
    case "export_failed":
    case "erasure_late":
      return may(privacyRoles)
        ? { href: "/admin/data-requests", label: "Open data requests" }
        : null;
    case "erasure_held":
      return may(safetyRoles) ? { href: "/admin/safety", label: "Open safety" } : null;
    case "sms_cap_near":
    case "sms_cap_reached":
    case "sms_newcomers_full":
    case "sms_ip_near":
      return may(ownerOnly) ? { href: "/admin/config", label: "Open settings" } : null;
    case "travel_times_failed":
      return may(ownerOnly) ? { href: "/admin/config", label: "Open settings" } : null;
    case "captured_not_booked":
      return may(moneyRoles) ? { href: paymentsPath("all"), label: "Open payments" } : null;
    case "review_late":
      return may(reviewerRoles) ? { href: "/admin/review", label: "Review profiles" } : null;
    case "calls_late":
      return may(safetyRoles)
        ? { href: "/admin/verification", label: "Open identity checks" }
        : null;
    case "fairness_gap":
      return { href: "/admin/fairness", label: "Open fairness" };
    case "api_slow":
    case "api_errors":
    case "slow_queries":
      return { href: "/admin/service", label: "Open service levels" };
    case "match_run_empty":
    case "match_run_failed":
    case "match_run_missing":
    case "match_run_slow":
    case "drop_run_missing":
    case "drop_not_sent":
    case "drop_unreviewed":
      return may(reviewerRoles) && typeof context.city_code === "string"
        ? {
            href: `/admin/matches?city=${encodeURIComponent(context.city_code)}`,
            label: "Open matching",
          }
        : null;
    default:
      return alert.kind.startsWith("slots_") && may(ownerOnly)
        ? { href: "/admin/venues", label: "Add times" }
        : null;
  }
}
