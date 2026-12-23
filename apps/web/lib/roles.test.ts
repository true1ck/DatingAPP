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
    "/admin/members",
    "/admin/payments",
    ...review,
    "/admin/venues",
    "/admin/staff",
  ]);
});

test("other staff see only what they may open", () => {
  assert.deepEqual(menu("reviewer"), ["/admin", ...review]);
  assert.deepEqual(menu("safety"), [
    "/admin",
    "/admin/safety",
    "/admin/verification",
    "/admin/members",
  ]);
  assert.deepEqual(menu("support"), ["/admin", "/admin/members", "/admin/payments"]);
  assert.deepEqual(menu("analyst"), ["/admin"]);
});

test("two roles add up, and no role opens nothing", () => {
  assert.equal(hasRole(["support", "reviewer"], reviewerRoles), true);
  assert.deepEqual(menu(), []);
});
