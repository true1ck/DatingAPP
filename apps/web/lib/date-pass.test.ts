import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { datePassOf, homePriceLine, legalDatePass, withDatePass } from "./date-pass.ts";
import { withDataHandling, withNoticeDate } from "./data-handling.ts";
import { PUBLISHED_DOCUMENTS } from "./legal.ts";

const read = (file: string) =>
  readFileSync(new URL(`../../../packages/copy/${file}`, import.meta.url), "utf8");
const on = datePassOf({
  date_pass: { enabled: true, price_paise: 39900 },
  date_pass_free_genders: ["woman"],
})!;
const off = { ...on, enabled: false };

test("the home page says who pays", () => {
  assert.equal(
    homePriceLine(on),
    "Joining is free. A first date takes a date pass of ₹399, shown to you before you pay. Women are not charged.",
  );
  assert.equal(homePriceLine(off), "Free at present.");
  assert.equal(homePriceLine({ ...on, free: ["woman", "man", "nonbinary"] }), "Free at present.");
  assert.equal(homePriceLine(null), null);
});

test("the legal sentences follow the settings, and claim nothing without them", () => {
  assert.match(legalDatePass(on), /date pass of ₹399.*Women are not charged.*picks the time first pays/);
  assert.doesNotMatch(legalDatePass(on), /free/);
  assert.match(legalDatePass({ ...on, free: [] }), /the one who picks the time first\.$/);
  assert.match(legalDatePass(off), /free at present/);
  assert.doesNotMatch(legalDatePass(null), /free|₹/);
});

test("the terms and the refund rules take their price from the settings", () => {
  for (const file of ["terms.md", "refunds.md"]) {
    const published = withDatePass(read(file), on);
    assert.match(published, /₹399/, file);
    assert.doesNotMatch(published, /free at present/, file);
  }
  for (const file of PUBLISHED_DOCUMENTS) {
    // Every mark a page fills, as components/legal-page.tsx does.
    assert.doesNotMatch(withNoticeDate(withDataHandling(withDatePass(read(file), off), null), null), /\{\{/, file);
  }
});
