import assert from "node:assert/strict";
import { test } from "node:test";
import { cafeClaimWords, cafeWords, type CafeRecord } from "./cafe.ts";

test("the café's word on each person, or that there is none", () => {
  const records: CafeRecord[] = [
    { date_id: "d", user_id: "a", came: true, at: "2026-01-01T00:00:00Z" },
    { date_id: "d", user_id: "b", came: false, at: "2026-01-01T00:00:00Z" },
  ];
  assert.equal(cafeWords(records, "d", "a", "Asha"), "The café says Asha came.");
  assert.equal(cafeWords(records, "d", "b", "Ravi"), "The café says Ravi did not come.");
  assert.equal(cafeWords(records, "e", "a", "Asha"), "The café has not said whether Asha came.");
});

test("what was made of it is said with it", () => {
  assert.match(cafeClaimWords({ claim: null, claimed: false }), /^Neither of them/);
  assert.match(cafeClaimWords({ claim: null, claimed: true }), /^One of them/);
  assert.match(cafeClaimWords({ claim: "disputed", claimed: true }), /waiting for a decision/);
});
