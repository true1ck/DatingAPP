import assert from "node:assert/strict";
import { test } from "node:test";
import { adminMenu, hasRole, reviewerRoles, type StaffRole } from "./roles.ts";

const menu = (...roles: StaffRole[]) => adminMenu(roles).map((s) => s.href);

test("owners and reviewers see the review pages; cafés are the owner's", () => {
  const review = ["/admin", "/admin/matches", "/admin/review", "/admin/edits"];
  assert.deepEqual(menu("owner"), [...review, "/admin/venues"]);
  assert.deepEqual(menu("reviewer"), review);
});

test("other staff see only what they may open", () => {
  for (const role of ["safety", "support", "analyst"] as const) {
    assert.deepEqual(menu(role), ["/admin"], role);
  }
});

test("two roles add up, and no role opens nothing", () => {
  assert.equal(hasRole(["support", "reviewer"], reviewerRoles), true);
  assert.deepEqual(menu(), []);
});
