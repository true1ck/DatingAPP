import assert from "node:assert/strict";
import { test } from "node:test";
import { formatParts, matchError, matchNotice, PAGE_SIZE, pageOf } from "./matches.ts";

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
