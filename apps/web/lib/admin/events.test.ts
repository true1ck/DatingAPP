import assert from "node:assert/strict";
import { test } from "node:test";
import { endedWords, eventError, eventNotice, guestWords } from "./events.ts";

test("guests and finished events read as words", () => {
  assert.equal(guestWords("waitlisted"), "Waiting for a place");
  assert.equal(guestWords("no_show"), "no show");
  assert.equal(guestWords("constructor"), "constructor");
  assert.equal(endedWords({ cancelled_at: "2026-12-20T10:00:00Z" }), "Cancelled");
  assert.equal(endedWords({ cancelled_at: null }), "Over");
});

test("says why a correction to an event was refused", () => {
  assert.match(eventError("change_waiting")!, /Decide that first/);
  assert.match(eventError("contains_contact_details")!, /contact details/);
  assert.match(eventNotice("edited")!, /Members see the new words/);
});
