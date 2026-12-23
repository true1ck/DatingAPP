import assert from "node:assert/strict";
import { test } from "node:test";
import { formatClock, formatDate, formatDateTime, rupees, waitingFor, weekdayName } from "./format.ts";

test("times are Indian times", () => {
  // 17:35 UTC is 23:05 in India.
  assert.equal(formatDateTime("2026-12-23T17:35:00+00:00"), "Wed 23 Dec, 11:05 PM");
  // Late on the 23rd in UTC is already the 24th in India.
  assert.equal(formatDate("2026-12-23T20:00:00Z"), "Thursday 24 December");
  assert.equal(formatDate("2026-12-24"), "Thursday 24 December");
});

test("clock times and weekdays read naturally", () => {
  assert.equal(formatClock("20:00"), "8 PM");
  assert.equal(formatClock("19:30"), "7:30 PM");
  assert.equal(formatClock("00:00"), "12 AM");
  assert.equal(weekdayName(4), "Thursday");
});

test("waiting times use the largest whole unit", () => {
  const now = new Date("2026-12-23T12:00:00Z");
  assert.equal(waitingFor("2026-12-23T11:20:00Z", now), "40 min");
  assert.equal(waitingFor("2026-12-22T11:00:00Z", now), "25 h");
  assert.equal(waitingFor("2026-12-20T12:00:00Z", now), "3 days");
  assert.equal(waitingFor("2026-12-24T12:00:00Z", now), "0 min");
});

test("money is shown from paise", () => {
  assert.equal(rupees(39900), "₹399");
  assert.equal(rupees(239450), "₹2,394.50");
});
