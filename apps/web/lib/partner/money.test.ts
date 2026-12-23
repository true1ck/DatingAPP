import assert from "node:assert/strict";
import { test } from "node:test";
import { codeFromForm, codeState } from "./codes.ts";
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

test("reads the new-code form", () => {
  const form = (values: Record<string, string>) => {
    const data = new FormData();
    for (const [name, value] of Object.entries(values)) data.set(name, value);
    return data;
  };
  assert.deepEqual(codeFromForm(form({ code: "run club-1", event_id: "", max_uses: "20" })), {
    code: "RUNCLUB1",
    event_id: null,
    max_uses: 20,
    wrong: [],
  });
  assert.deepEqual(codeFromForm(form({})), {
    code: null,
    event_id: null,
    max_uses: null,
    wrong: [],
  });
  assert.deepEqual(codeFromForm(form({ code: "ab!", max_uses: "0" })).wrong, ["code", "max_uses"]);
  assert.equal(codeState({ is_active: true, uses: 2, max_uses: 2 }), "Used up");
  assert.equal(codeState({ is_active: false, uses: 0, max_uses: null }), "Stopped");
  assert.equal(codeState({ is_active: true, uses: 0, max_uses: null }), "Working");
});
