import assert from "node:assert/strict";
import { test } from "node:test";
import {
  canStillSend,
  formatParts,
  holdTime,
  matchError,
  matchNotice,
  medianScore,
  PAGE_SIZE,
  pageOf,
} from "./matches.ts";

test("only known codes and numbers reach the page", () => {
  assert.equal(matchError(undefined), null);
  assert.equal(matchError("<b>hi</b>"), "That didn't work. Try again.");
  assert.equal(matchNotice("sent", "12"), "Sent to 12 members.");
  assert.equal(matchNotice("sent", "<script>"), "Sent to 0 members.");
  assert.equal(matchNotice("hello", "1"), null);
});

test("pages stay in range", () => {
  const items = Array.from({ length: PAGE_SIZE + 3 }, (_, i) => i);
  assert.deepEqual(pageOf(items, 2), { items: [25, 26, 27], page: 2, pages: 2 });
  assert.equal(pageOf(items, 99).page, 2);
  assert.equal(pageOf(items, Number.NaN).page, 1);
  assert.deepEqual(pageOf([], 1), { items: [], page: 1, pages: 1 });
});

test("score parts read as words", () => {
  assert.equal(formatParts({ nice_to_haves: 1, values: 0.5 }), "nice to haves 1.00 · values 0.50");
  assert.equal(formatParts(undefined), "");
});

test("finds the middle score and the time unreviewed pairs are held", () => {
  assert.equal(medianScore([{ final: 0.9 }, { final: 0.5 }, { final: null }]), 0.7);
  assert.equal(medianScore([{ final: 0.9 }, { final: 0.5 }, { final: 0.8 }]), 0.8);
  assert.equal(medianScore([]), null);
  assert.equal(holdTime("20:00"), "19:30");
  assert.equal(holdTime("00:15"), "23:45");
});

test("a run can be sent until two days after its Thursday, by the Indian date", () => {
  // 18:00 UTC on Saturday is 23:30 in India; an hour later it is Sunday there.
  assert.equal(canStillSend("2026-12-24", new Date("2026-12-26T18:00:00Z")), true);
  assert.equal(canStillSend("2026-12-24", new Date("2026-12-26T19:00:00Z")), false);
  assert.equal(canStillSend("2026-12-31", new Date("2026-12-23T10:00:00Z")), true);
});
