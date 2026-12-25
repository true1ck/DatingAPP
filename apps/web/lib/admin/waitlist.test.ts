import assert from "node:assert/strict";
import { test } from "node:test";
import {
  admittedWords,
  balanceWords,
  genderWords,
  sourceWords,
  waitlistError,
} from "./waitlist.ts";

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
  for (const told of ["push", "sms", undefined, "<b>"]) {
    assert.equal(admittedWords(told).unheard, false);
  }
  assert.doesNotMatch(admittedWords(undefined).words, /told/);
});

test("at night in India, says the message waits for the morning", () => {
  // 06:07 and 22:00 in India are inside quiet hours; 08:00 and 21:59 are not.
  for (const night of ["2026-12-25T00:37:00Z", "2026-12-25T16:30:00Z", "2026-12-25T02:29:00Z"]) {
    assert.match(admittedWords("sms", new Date(night)).words, /at 8 AM/, night);
    assert.match(admittedWords("push", new Date(night)).words, /at 8 AM/, night);
    assert.doesNotMatch(admittedWords("sms", new Date(night)).words, /on its way/, night);
  }
  for (const day of ["2026-12-25T02:30:00Z", "2026-12-25T16:29:00Z"]) {
    assert.match(admittedWords("sms", new Date(day)).words, /on its way/, day);
    assert.match(admittedWords("push", new Date(day)).words, /on its way/, day);
  }
});

test("says where a place came from", () => {
  assert.equal(sourceWords("organic", null), null);
  assert.equal(sourceWords(null, null), null);
  assert.equal(sourceWords("invite", null), "an invite code");
  assert.equal(sourceWords("partner:KETTLE", "Blue Kettle"), "Blue Kettle (code KETTLE)");
  assert.equal(sourceWords("partner:GONE", null), "partner code GONE");
  assert.equal(sourceWords("insta-asha", null), "the link tagged “insta-asha”");
});
