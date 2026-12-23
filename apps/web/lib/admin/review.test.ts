import assert from "node:assert/strict";
import { test } from "node:test";
import { reviewError } from "./review.ts";

test("shows its own words for known codes and nothing from the address bar", () => {
  assert.equal(reviewError("not_allowed"), "Your role can't do this.");
  assert.equal(reviewError("Send your password to…"), "That didn't work. Try again.");
  assert.equal(reviewError(undefined), null);
});
