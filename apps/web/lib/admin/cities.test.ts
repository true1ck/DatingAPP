import assert from "node:assert/strict";
import { test } from "node:test";
import { cityName, poolWarning } from "./cities.ts";

test("a city is said by name, and an unknown one by its code", () => {
  const cities = [{ code: "blr", name: "Bengaluru" }];
  assert.equal(cityName(cities, "blr"), "Bengaluru");
  assert.equal(cityName(cities, "pnq"), "PNQ");
  assert.equal(cityName(cities, null), "");
});

test("switching matching on says who is ready, and when that is too few", () => {
  const pool = { name: "Pune", weekly_matching_open: false, women: 1, men: 212, nonbinary: 0 };
  assert.equal(
    poolWarning(pool),
    "Pune has 1 woman and 212 men ready to be introduced. Weekly introductions are meant to start at about 150 women and 150 men: with fewer, matches are weak and weeks come up empty. Until then, introduce people by hand or through events.",
  );
  assert.equal(
    poolWarning({ ...pool, women: 150, men: 150, nonbinary: 2 }),
    "Pune has 150 women, 150 men and 2 nonbinary members ready to be introduced. Weekly introductions are meant to start at about 150 women and 150 men, and it has them.",
  );
});
