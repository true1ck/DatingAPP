import assert from "node:assert/strict";
import { test } from "node:test";
import { datesNotice, onIt, splitTimes, timeWords, type CafeTime } from "./dates.ts";

const time = (booked: string[][], being_booked = 0): CafeTime => ({
  slot_id: "s",
  venue: "Corner",
  starts_at: "2027-01-02T13:30:00Z",
  booked,
  being_booked,
});

test("says when in Indian time, and who by first name", () => {
  assert.equal(timeWords(time([])), "Saturday 2 January, 7:00 PM");
  assert.equal(onIt(time([["Asha", "Ravi"]])), "Asha and Ravi");
  assert.equal(onIt(time([["Asha", "Ravi"]], 1)), "Asha and Ravi · being booked");
  assert.equal(onIt(time([])), "Open");
});

test("lists tables to hold apart from open times", () => {
  const times = [time([]), time([["Asha", "Ravi"]]), time([], 1)];
  const { booked, open } = splitTimes(times);
  assert.deepEqual([booked.length, open.length], [1, 2]);
  assert.equal(datesNotice("toString"), null);
});
