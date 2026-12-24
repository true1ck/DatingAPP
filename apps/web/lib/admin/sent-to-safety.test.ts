import assert from "node:assert/strict";
import { test } from "node:test";
import { decidedAbout, safetyOutcome, type SentToSafety } from "./sent-to-safety.ts";

test("the reviewer reads what safety decided, in words", () => {
  assert.equal(safetyOutcome({ open: true, decision: null }), "With the safety team");
  assert.equal(safetyOutcome({ open: false, decision: "dismiss" }), "Safety dismissed it");
  assert.equal(safetyOutcome({ open: false, decision: "underage" }), "Safety closed the account as under age");
  assert.equal(safetyOutcome({ open: false, decision: "toString" }), "Safety closed it");
});

test("a profile shows only the concerns about it that are closed", () => {
  const item = (user_id: string, open: boolean) => ({ user_id, open }) as SentToSafety;
  const items = [item("a", true), item("a", false), item("b", false)];
  assert.deepEqual(decidedAbout(items, "a"), [items[1]]);
});
