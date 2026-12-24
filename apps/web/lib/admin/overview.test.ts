import assert from "node:assert/strict";
import { test } from "node:test";
import { inviteFix } from "./invite.ts";
import { acknowledgedWords, canAcknowledge, missingSettings } from "./overview.ts";

test("only owners and safety staff are offered an urgent alert to acknowledge", () => {
  const urgent = { severity: "p0", kind: "checkin_help" };
  assert.equal(canAcknowledge(urgent, ["owner"]), true);
  assert.equal(canAcknowledge(urgent, ["safety"]), true);
  assert.equal(canAcknowledge(urgent, ["support"]), false);
  assert.equal(canAcknowledge(urgent, ["analyst"]), false);
});

test("an alert is offered only to a role that can act on it", () => {
  const report = { severity: "warn", kind: "report_p1" };
  assert.equal(canAcknowledge(report, ["safety"]), true);
  assert.equal(canAcknowledge(report, ["support", "reviewer"]), false);
  const message = { severity: "warn", kind: "support_safety" };
  assert.equal(canAcknowledge(message, ["support"]), true);
  assert.equal(canAcknowledge(message, ["reviewer"]), false);
  const slots = { severity: "warn", kind: "slots_low" };
  assert.equal(canAcknowledge(slots, ["reviewer"]), false);
  assert.equal(canAcknowledge(slots, ["owner"]), true);
  assert.equal(canAcknowledge(slots, ["analyst"]), false);
  const run = { severity: "warn", kind: "match_run_missing" };
  assert.equal(canAcknowledge(run, ["support"]), false);
  assert.equal(canAcknowledge(run, ["safety"]), false);
  assert.equal(canAcknowledge(run, ["reviewer"]), true);
  const refund = { severity: "p0", kind: "refund_failed" };
  assert.equal(canAcknowledge(refund, ["safety"]), false);
  assert.equal(canAcknowledge(refund, ["support"]), true);
  assert.equal(canAcknowledge({ severity: "p0", kind: "sms_cap_reached" }, ["safety"]), false);
  assert.equal(canAcknowledge({ severity: "p0", kind: "something_new" }, ["safety"]), true);
  assert.equal(canAcknowledge({ severity: "warn", kind: "something_new" }, ["safety"]), false);
});

test("an acknowledged alert says who took it", () => {
  assert.equal(acknowledgedWords({ acked_by: "me" }, "me"), "acknowledged by you");
  assert.equal(acknowledgedWords({ acked_by: "them" }, "me"), "acknowledged by a colleague");
});

test("launch settings that are still empty are named", () => {
  const missing = missingSettings([
    { key: "site_url", value: "" },
    { key: "support_email", value: "help@example.test" },
    { key: "grievance_officer", value: { name: "A", email: "" } },
    { key: "privacy_contact", value: { name: "", email: "privacy@example.test" } },
    { key: "api_url", value: null },
  ]);
  assert.deepEqual(
    missing.map((m) => m.key),
    ["site_url", "grievance_officer"],
  );
});

test("an invitation stopped by an unset address says where to set it", () => {
  assert.equal(inviteFix("site_url_missing")?.href, "/admin/config/site_url");
  assert.equal(inviteFix("already_member"), undefined);
});

test("late identity calls are for those who make them", () => {
  const calls = { severity: "warn", kind: "calls_late" };
  assert.equal(canAcknowledge(calls, ["safety"]), true);
  assert.equal(canAcknowledge(calls, ["reviewer"]), false);
});
