import assert from "node:assert/strict";
import { test } from "node:test";
import { isProtectedPath } from "./paths.ts";

test("protects the role areas and their children", () => {
  for (const path of ["/admin", "/admin/review", "/partner", "/partner/events/1/door"]) {
    assert.equal(isProtectedPath(path), true, path);
  }
});

test("leaves public pages alone", () => {
  for (const path of ["/", "/login", "/auth/callback", "/no-access", "/administrator"]) {
    assert.equal(isProtectedPath(path), false, path);
  }
});
