import assert from "node:assert/strict";
import { test } from "node:test";
import { isProtectedPath, isStaffAction, usesSession } from "./paths.ts";

test("protects the role areas and their children", () => {
  for (const path of ["/admin", "/admin/review", "/admin/mfa", "/partner", "/partner/events/1/door", "/home"]) {
    assert.equal(isProtectedPath(path), true, path);
    assert.equal(usesSession(path), true, path);
  }
});

test("sign-in pages use the session without requiring it", () => {
  for (const path of ["/login", "/auth/callback", "/auth/confirm", "/no-access"]) {
    assert.equal(isProtectedPath(path), false, path);
    assert.equal(usesSession(path), true, path);
  }
});

test("public pages never touch the session", () => {
  for (const path of ["/", "/privacy", "/i/ABC123", "/download", "/healthz", "/administrator", "/authors"]) {
    assert.equal(isProtectedPath(path), false, path);
    assert.equal(usesSession(path), false, path);
  }
});

test("only a staff page's own actions go on without a session", () => {
  const action = new Headers({ "next-action": "abc" });
  assert.equal(isStaffAction("/admin/safety/1", "POST", action), true);
  assert.equal(isStaffAction("/admin", "POST", action), true);
  assert.equal(isStaffAction("/admin/safety/1", "GET", action), false);
  assert.equal(isStaffAction("/admin/safety/1", "POST", new Headers()), false);
  assert.equal(isStaffAction("/partner/events", "POST", action), false);
});
