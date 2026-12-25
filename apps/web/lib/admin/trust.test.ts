import assert from "node:assert/strict";
import { test } from "node:test";
import {
  faceWords,
  reviewStatsWords,
  selfieError,
  selfieNotice,
  selfieReasonWords,
  waitWords,
} from "./trust.ts";

test("the median wait is said in the largest sensible unit", () => {
  assert.equal(waitWords(40), "1 min");
  assert.equal(waitWords(59 * 60), "59 min");
  assert.equal(waitWords(3 * 3600 + 100), "3 h");
  assert.equal(waitWords(3 * 86400), "3 days");
});

test("the review page says how many the median is of", () => {
  assert.equal(
    reviewStatsWords({ days: 30, decided: 1, median_seconds: 7200 }),
    "Median review time: 2 h from sending in to a decision (1 profile, last 30 days).",
  );
  assert.equal(
    reviewStatsWords({ days: 30, decided: 0, median_seconds: null }),
    "No profile was decided in the last 30 days.",
  );
});

test("a banned face is named by what is kept of it", () => {
  assert.equal(
    faceWords({ first_name: "Ravi", gender: "man", birth_year: 1996 }),
    "Ravi, Man, born 1996",
  );
  assert.equal(faceWords({ first_name: null, gender: null, birth_year: null }), "A banned account");
});

test("selfie checks speak plainly, and unknown codes are not shown", () => {
  assert.equal(selfieReasonWords("photos"), "Most of the photos are new");
  assert.equal(selfieReasonWords("other"), "other");
  assert.match(selfieError("reason_required")!, /reads it/);
  assert.equal(selfieNotice("accepted"), "Accepted. They are told there is nothing else to do.");
  assert.equal(selfieNotice("toString"), null);
});
