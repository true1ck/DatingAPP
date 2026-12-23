import assert from "node:assert/strict";
import { test } from "node:test";
import { adminMenu, hasRole, reviewerRoles, type StaffRole } from "./roles.ts";

const menu = (...roles: StaffRole[]) => adminMenu(roles).map((s) => s.href);

const review = ["/admin/matches", "/admin/review", "/admin/edits"];

test("an owner sees everything, safety first", () => {
  assert.deepEqual(menu("owner"), [
    "/admin",
    "/admin/safety",
    "/admin/verification",
    "/admin/support",
    "/admin/members",
    "/admin/payments",
    ...review,
    "/admin/events",
    "/admin/venues",
    "/admin/partners",
    "/admin/numbers",
    "/admin/data-requests",
    "/admin/config",
    "/admin/staff",
  ]);
});

test("other staff see only what they may open", () => {
  assert.deepEqual(menu("reviewer"), ["/admin", ...review, "/admin/events", "/admin/numbers"]);
  assert.deepEqual(menu("safety"), [
    "/admin",
    "/admin/safety",
    "/admin/verification",
    "/admin/members",
    "/admin/events",
    "/admin/numbers",
  ]);
  assert.deepEqual(menu("support"), [
    "/admin",
    "/admin/support",
    "/admin/members",
    "/admin/payments",
    "/admin/numbers",
    "/admin/data-requests",
  ]);
  assert.deepEqual(menu("analyst"), ["/admin", "/admin/numbers"]);
});

test("two roles add up, and no role opens nothing", () => {
  assert.equal(hasRole(["support", "reviewer"], reviewerRoles), true);
  assert.deepEqual(menu(), []);
});
