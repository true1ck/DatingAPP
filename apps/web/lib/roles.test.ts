import assert from "node:assert/strict";
import { test } from "node:test";
import {
  adminMenu,
  hasRole,
  noAccess,
  privacyRoles,
  reviewerRoles,
  staffDetour,
  supportRoles,
  type StaffRole,
} from "./roles.ts";

const menu = (...roles: StaffRole[]) => adminMenu(roles).map((s) => s.href);

const review = ["/admin/matches", "/admin/review", "/admin/edits"];

test("an owner sees everything, safety first", () => {
  assert.deepEqual(menu("owner"), [
    "/admin",
    "/admin/safety",
    "/admin/verification",
    "/admin/support",
    "/admin/members",
    "/admin/waitlist",
    "/admin/payments",
    ...review,
    "/admin/events",
    "/admin/venues",
    "/admin/partners",
    "/admin/numbers",
    "/admin/fairness",
    "/admin/feedback",
    "/admin/service",
    "/admin/data-requests",
    "/admin/breach",
    "/admin/config",
    "/admin/staff",
    "/admin/mfa",
  ]);
});

test("other staff see only what they may open", () => {
  assert.deepEqual(menu("reviewer"), [
    "/admin",
    ...review,
    "/admin/events",
    "/admin/numbers",
    "/admin/fairness",
    "/admin/service",
    "/admin/mfa",
  ]);
  assert.deepEqual(menu("safety"), [
    "/admin",
    "/admin/safety",
    "/admin/verification",
    "/admin/support",
    "/admin/members",
    "/admin/events",
    "/admin/numbers",
    "/admin/fairness",
    "/admin/feedback",
    "/admin/service",
    "/admin/mfa",
  ]);
  assert.deepEqual(menu("support"), [
    "/admin",
    "/admin/support",
    "/admin/members",
    "/admin/waitlist",
    "/admin/payments",
    "/admin/numbers",
    "/admin/fairness",
    "/admin/service",
    "/admin/data-requests",
    "/admin/mfa",
  ]);
  assert.deepEqual(menu("analyst"), [
    "/admin",
    "/admin/numbers",
    "/admin/fairness",
    "/admin/service",
    "/admin/mfa",
  ]);
});

test("two roles add up, and no role opens nothing", () => {
  assert.equal(hasRole(["support", "reviewer"], reviewerRoles), true);
  assert.deepEqual(menu(), []);
});

test("a staff session that has ended is sent to sign in, not to the second step", () => {
  const viewer = { roles: ["owner"] as StaffRole[], sessionExpired: false, needsSecondFactor: false };
  assert.equal(staffDetour(viewer), null);
  assert.equal(staffDetour({ ...viewer, needsSecondFactor: true }), "/admin/mfa");
  // The database counts neither, so both are true of an old session.
  assert.equal(
    staffDetour({ ...viewer, sessionExpired: true, needsSecondFactor: true }),
    "/login?status=expired",
  );
  assert.equal(staffDetour({ ...viewer, roles: [] }), "/no-access");
  assert.equal(staffDetour({ ...viewer, roles: ["analyst"] }, reviewerRoles), "/admin?denied=1");
});

test("safety staff work the support inbox, but not requests about data", () => {
  assert.equal(hasRole(["safety"], supportRoles), true);
  assert.equal(hasRole(["safety"], privacyRoles), false);
  assert.equal(hasRole(["support"], privacyRoles), true);
});

test("someone turned away is told what their account is for", () => {
  assert.deepEqual(noAccess({ roles: [], partner: true }), {
    say: "This part is for Mila staff.",
    home: { href: "/partner", label: "Go to your partner pages" },
  });
  assert.deepEqual(noAccess({ roles: ["support"], partner: false }), {
    say: "This part is for partners.",
    home: { href: "/admin", label: "Go to the admin tool" },
  });
  assert.equal(noAccess({ roles: [], partner: false }).home, null);
});
