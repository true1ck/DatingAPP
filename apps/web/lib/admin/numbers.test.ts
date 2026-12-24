import assert from "node:assert/strict";
import { test } from "node:test";
import { dateParam, shownTile, type Tile } from "./numbers.ts";

const tile = (key: string, n: number, d: number | null, target: number | null): Tile => ({
  key,
  numerator: n,
  denominator: d,
  target,
  value: d === null ? n : d === 0 ? null : Math.round((n / d) * 10000) / 10000,
});

test("few cases show the count, not a percentage", () => {
  assert.deepEqual(shownTile(tile("mutual_rate", 1, 4, 0.3)), {
    label: "Introductions with two yeses",
    value: "1 of 4",
    note: "target 30%",
    missed: false,
  });
});

test("enough cases show a percentage with the count, and a missed target", () => {
  const shown = shownTile(tile("show_up_rate", 17, 20, 0.9));
  assert.equal(shown.value, "85%");
  assert.equal(shown.note, "17 of 20 · target 90% · missed");
  assert.equal(shown.missed, true);
});

test("averages, days, counts and nothing yet", () => {
  assert.equal(shownTile(tile("verified_per_event", 25, 2, 10)).value, "12.5");
  const days = shownTile({ key: "days_to_first_intro", value: 12, numerator: 12, denominator: 30, target: 10 });
  assert.equal(days.note, "30 members · target 10 days or fewer · missed");
  assert.equal(shownTile(tile("dates_booked", 0, null, null)).value, "0");
  assert.equal(shownTile(tile("booked_rate", 0, 0, 0.4)).value, "None yet");
});

test("only real dates are read from the address", () => {
  assert.equal(dateParam("2026-02-28"), "2026-02-28");
  assert.equal(dateParam("2026-02-30"), null);
  assert.equal(dateParam("yesterday"), null);
  assert.equal(dateParam(["2026-02-28"]), null);
});
