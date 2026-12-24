import assert from "node:assert/strict";
import { test } from "node:test";
import { admitted, AGAIN_AFTER_MS, findGuests, freshScan, refused, ticketCode } from "./door.ts";

test("keeps a ticket code's capitals and drops typed spaces", () => {
  assert.equal(ticketCode(" a4QU goMS t4j9 "), "a4QUgoMSt4j9");
  assert.equal(ticketCode("ab-CD_12"), "ab-CD_12");
  for (const other of ["", "abc", "https://example.test/x", "upi://pay?pa=a@b"]) {
    assert.equal(ticketCode(other), null, other);
  }
});

test("says who came in, or that they already had", () => {
  const guest = {
    first_name: "Priya",
    initial: "S",
    checked_in_at: "2027-01-02T13:12:00Z",
    already: false,
  };
  assert.deepEqual(admitted(guest), {
    kind: "in",
    title: "Priya S. is in",
    detail: "Checked in at 6:42 PM.",
  });
  assert.equal(admitted({ ...guest, already: true }).title, "Already in at 6:42 PM");
});

test("has its own words for each refusal", () => {
  assert.equal(refused("wrong_event").title, "Wrong event");
  assert.equal(refused("ticket_invalid").title, "Not a valid ticket");
  assert.equal(refused("not_open").title, "Check-in is closed");
  assert.equal(refused("boom").title, "That didn't work");
  assert.equal(refused("toString").title, "That didn't work");
  assert.equal(refused("offline").title, "No connection");
});

test("sends a ticket held in front of the camera once", () => {
  const seen = new Map<string, number>();
  assert.equal(freshScan(seen, "one", 0), true);
  // Still in view, frame after frame, for longer than the pause.
  for (let at = 200; at <= 3 * AGAIN_AFTER_MS; at += 200) {
    assert.equal(freshScan(seen, "one", at), false);
  }
  assert.equal(freshScan(seen, "two", 3 * AGAIN_AFTER_MS), true);
  // Taken away and shown again later.
  assert.equal(freshScan(seen, "one", 5 * AGAIN_AFTER_MS), true);
});

test("takes a short code however it was typed, and leaves the rest to the database", () => {
  assert.equal(ticketCode("k7p 2mq"), "k7p2mq");
  assert.equal(ticketCode("K7P-2MQ"), "K7P-2MQ");
  assert.match(refused("unreadable").detail, /under the QR/);
});

test("finds a guest by part of their name", () => {
  const guests = [
    { first_name: "Priya", initial: "S" },
    { first_name: "Kabir", initial: null },
  ];
  assert.deepEqual(findGuests(guests, " pri"), [guests[0]]);
  assert.deepEqual(findGuests(guests, "bir"), [guests[1]]);
  assert.deepEqual(findGuests(guests, ""), guests);
  assert.deepEqual(findGuests(guests, "zed"), []);
});
