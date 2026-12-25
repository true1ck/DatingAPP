import assert from "node:assert/strict";
import { test } from "node:test";
import { alertLink } from "./alerts.ts";

const link = (kind: string, context: unknown, role: Parameters<typeof alertLink>[1][number]) =>
  alertLink({ kind, context }, [role])?.href ?? null;

test("an alert links to its page for those who may open it", () => {
  assert.equal(link("support_safety", { request_id: "r" }, "support"), "/admin/support?show=safety");
  assert.equal(link("support_safety", { request_id: "r" }, "safety"), "/admin/support?show=safety");
  assert.equal(link("support_safety", { request_id: "r" }, "analyst"), null);
  assert.equal(link("checkin", { checkin_id: "c" }, "safety"), "/admin/safety/checkin/c");
  assert.equal(link("checkin", { checkin_id: "c" }, "reviewer"), null);
  assert.equal(link("export_failed", null, "owner"), "/admin/data-requests");
  assert.equal(link("slots_low", { city_code: "blr" }, "owner"), "/admin/venues");
  assert.equal(link("disk_full", {}, "owner"), null);
});

test("a locked staff account and a refund inside the notice period lead somewhere", () => {
  assert.equal(link("mfa_locked", { user_id: "u" }, "owner"), "/admin/staff");
  assert.equal(link("access_review_due", {}, "owner"), "/admin/staff");
  assert.equal(link("mfa_locked", { user_id: "u" }, "safety"), null);
  assert.equal(link("late_refund", { report_id: "r" }, "safety"), "/admin/safety/r");
  assert.equal(link("late_refund", { report_id: "r" }, "owner"), "/admin/safety/r");
  assert.equal(link("late_refund", { report_id: "r" }, "support"), null);
});

test("a matching run that failed leads to its city's review page", () => {
  for (const kind of ["match_run_failed", "match_run_missing", "match_run_slow", "match_run_empty"]) {
    assert.equal(link(kind, { city_code: "blr" }, "reviewer"), "/admin/matches?city=blr");
    assert.equal(link(kind, { city_code: "blr" }, "owner"), "/admin/matches?city=blr");
    assert.equal(link(kind, { city_code: "blr" }, "support"), null);
    assert.equal(link(kind, {}, "reviewer"), null);
  }
});

test("an alert about sign-in texts leads the owner to the limits", () => {
  for (const kind of ["sms_cap_near", "sms_cap_reached", "sms_newcomers_full", "sms_ip_near"]) {
    assert.equal(link(kind, {}, "owner"), "/admin/config");
    assert.equal(link(kind, {}, "safety"), null);
  }
});

test("a café that can't host leads the owner to that time", () => {
  const context = { venue_id: "v", slot_id: "s" };
  assert.equal(link("cafe_cannot_host", context, "owner"), "/admin/venues/v?slot=s#time");
  assert.equal(link("cafe_cannot_host", context, "safety"), null);
  assert.equal(link("cafe_cannot_host", {}, "owner"), null);
});

test("the drop's warnings and an unreachable café lead to where they are put right", () => {
  for (const kind of ["drop_run_missing", "drop_not_sent", "drop_unreviewed"]) {
    assert.equal(link(kind, { city_code: "blr" }, "reviewer"), "/admin/matches?city=blr");
    assert.equal(link(kind, { city_code: "blr" }, "safety"), null);
  }
  assert.equal(link("cafe_not_told", { venue_id: "v" }, "owner"), "/admin/venues/v");
  assert.equal(link("cafe_not_told", { venue_id: "v" }, "reviewer"), null);
});

test("a closed day with an event on it opens the event for those who decide", () => {
  const alert = { kind: "cafe_event_clash", context: { event_id: "e1", venue_id: "v" } };
  assert.equal(alertLink(alert, ["reviewer"])?.href, "/admin/events/e1");
  assert.equal(alertLink(alert, ["support"]), null);
});

test("late identity calls lead to the call list, never to a reviewer", () => {
  const alert = { kind: "calls_late", context: {} };
  assert.equal(alertLink(alert, ["safety"])?.href, "/admin/verification");
  assert.equal(alertLink(alert, ["owner"])?.href, "/admin/verification");
  assert.equal(alertLink(alert, ["reviewer"]), null);
});

test("fairness and service alerts lead to their pages", () => {
  assert.equal(link("fairness_gap", { city_code: "blr" }, "reviewer"), "/admin/fairness");
  for (const kind of ["api_slow", "api_errors", "slow_queries"]) {
    assert.equal(link(kind, {}, "owner"), "/admin/service");
  }
  assert.equal(link("travel_times_failed", {}, "owner"), "/admin/config");
});
