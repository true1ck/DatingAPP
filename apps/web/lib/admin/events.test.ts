import assert from "node:assert/strict";
import { test } from "node:test";
import { endedWords, eventError, eventNotice, firstDateWords, guestWords } from "./events.ts";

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

test("first-date times during an event are listed with what is taken", () => {
  assert.equal(firstDateWords([]), null);
  assert.equal(firstDateWords(undefined), null);
  assert.equal(
    firstDateWords([
      { starts_at: "2027-01-02T05:30:00Z", booked: 0, capacity: 2 },
      { starts_at: "2027-01-02T10:30:00Z", booked: 1, capacity: 2 },
    ]),
    "Sat 2 Jan, 11:00 AM (none taken); Sat 2 Jan, 4:00 PM (1 of 2 taken)",
  );
});

test("says why an event can't be approved for a day the café isn't taking them", () => {
  assert.match(eventError("venue_shut")!, /Get its yes first/);
  assert.match(eventNotice("cafe_agreed")!, /can be approved now/);
});
