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
  assert.equal(link("mfa_locked", { user_id: "u" }, "safety"), null);
  assert.equal(link("late_refund", { report_id: "r" }, "safety"), "/admin/safety/r");
  assert.equal(link("late_refund", { report_id: "r" }, "owner"), "/admin/safety/r");
  assert.equal(link("late_refund", { report_id: "r" }, "support"), null);
});
