import assert from "node:assert/strict";
import { test } from "node:test";
import { answerWords, beforeParam, viewParam, type FeedbackRow } from "./feedback.ts";

const row: FeedbackRow = {
  date_id: "d",
  created_at: "2030-01-12T10:00:00+00:00",
  city_code: "blr",
  date_at: null,
  member_id: "a",
  member: "Asha",
  other_id: "b",
  other: "Ravi",
  meet_again: "yes",
  matched_profile: "no",
  felt_safe: false,
  showed_up: true,
  comment: null,
  parts: null,
};

test("answers read as words, with concerns marked", () => {
  assert.deepEqual(answerWords(row), [
    { text: "Would meet again", concern: false },
    { text: "Not as their profile", concern: true },
    { text: "Did not feel safe", concern: true },
  ]);
  assert.deepEqual(
    answerWords({ ...row, showed_up: false, meet_again: null, matched_profile: null, felt_safe: null }),
    [{ text: "Ravi did not turn up", concern: true }],
  );
});

test("the view and the page are read from the address", () => {
  assert.equal(viewParam("concerns"), "concerns");
  assert.equal(viewParam("everything"), "matching");
  assert.equal(beforeParam("2030-01-12T10:00:00.5+00:00"), "2030-01-12T10:00:00.5+00:00");
  assert.equal(beforeParam("yesterday"), null);
  assert.equal(beforeParam(["2030-01-12T10:00:00Z"]), null);
});
