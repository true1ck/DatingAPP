import assert from "node:assert/strict";
import { test } from "node:test";
import { errorWords, quickMissed, quickWords, stale, uptimeWords } from "./service.ts";

test("levels are rounded down, so a miss never reads as met", () => {
  assert.equal(uptimeWords(0.99499), "99.49%");
  assert.equal(uptimeWords(1), "100.00%");
  assert.equal(uptimeWords(null), "Not measured");
  assert.equal(quickWords({ api_requests: 0, api_under_400: 0 }), "None yet");
  assert.equal(quickWords({ api_requests: 200, api_under_400: 189 }), "94.50%");
  assert.equal(quickMissed({ api_requests: 200, api_under_400: 189 }), true);
  assert.equal(quickMissed({ api_requests: 200, api_under_400: 190 }), false);
  assert.equal(errorWords({ requests: 10, errors: 1 }), "1 of 10");
});

test("a host that stopped reporting is said so", () => {
  const now = new Date("2030-01-01T12:00:00Z");
  assert.equal(stale("2030-01-01T11:50:00Z", now), false);
  assert.equal(stale("2030-01-01T11:40:00Z", now), true);
  assert.equal(stale(null, now), true);
});
