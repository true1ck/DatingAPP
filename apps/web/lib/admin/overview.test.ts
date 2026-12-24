import assert from "node:assert/strict";
import { test } from "node:test";
import { acknowledgedWords, canAcknowledge, missingSettings } from "./overview.ts";

test("only owners and safety staff are offered an urgent alert to acknowledge", () => {
  const urgent = { severity: "p0" };
  assert.equal(canAcknowledge(urgent, ["owner"]), true);
  assert.equal(canAcknowledge(urgent, ["safety"]), true);
  assert.equal(canAcknowledge(urgent, ["support"]), false);
  assert.equal(canAcknowledge(urgent, ["analyst"]), false);
  assert.equal(canAcknowledge({ severity: "warn" }, ["support"]), true);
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
