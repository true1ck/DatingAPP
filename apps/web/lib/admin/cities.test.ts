import assert from "node:assert/strict";
import { test } from "node:test";
import { cityName } from "./cities.ts";

test("a city is said by name, and an unknown one by its code", () => {
  const cities = [{ code: "blr", name: "Bengaluru" }];
  assert.equal(cityName(cities, "blr"), "Bengaluru");
  assert.equal(cityName(cities, "pnq"), "PNQ");
  assert.equal(cityName(cities, null), "");
});
