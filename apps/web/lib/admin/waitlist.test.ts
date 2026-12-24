import assert from "node:assert/strict";
import { test } from "node:test";
import { admittedWords, balanceWords, genderWords, waitlistError } from "./waitlist.ts";

test("says why people are waiting", () => {
  const city = { code: "blr", name: "Bengaluru", is_open: true, max_male_share: 0.55 };
  assert.match(balanceWords(city), /no more than 55%/);
  assert.match(balanceWords({ ...city, is_open: false }), /isn't open yet/);
  assert.equal(genderWords("man"), "Men");
  assert.equal(genderWords("toString"), "toString");
  assert.equal(waitlistError("not_found"), "They are no longer waiting.");
});

test("says when nothing tells the person who was let in", () => {
  assert.equal(admittedWords("nothing").unheard, true);
  assert.match(admittedWords("nothing").words, /Ring them/);
  for (const told of ["push", "sms", "screen", undefined, "<b>"]) {
    assert.equal(admittedWords(told).unheard, false);
  }
  assert.doesNotMatch(admittedWords(undefined).words, /told/);
});
