import assert from "node:assert/strict";
import { test } from "node:test";
import { monthDay, monthName, paise, thisMonth } from "./money.ts";

test("shows a share to the paisa, reversals with a minus", () => {
  assert.equal(paise(2475), "₹24.75");
  assert.equal(paise(-2475), "−₹24.75");
  assert.equal(paise(0), "₹0.00");
  assert.equal(paise(12345600), "₹1,23,456.00");
});

test("names months and takes only a real one from the address", () => {
  assert.equal(monthName("2026-12-01"), "December 2026");
  assert.equal(monthDay("2026-12"), "2026-12-01");
  for (const bad of ["2026-13", "2026-12-01", "x", undefined, ["2026-12"]]) {
    assert.equal(monthDay(bad), null);
  }
  // Just after midnight in India on the 1st.
  assert.equal(thisMonth(new Date("2026-12-31T19:00:00Z")), "2027-01-01");
});
