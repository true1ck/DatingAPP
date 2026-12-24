import assert from "node:assert/strict";
import { test } from "node:test";
import {
  closedWords,
  comingTables,
  datesError,
  datesNotice,
  onIt,
  splitTimes,
  timeWords,
  type CafeTime,
} from "./dates.ts";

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

test("shows the week's tables, and says which are today's", () => {
  const now = new Date("2027-01-02T04:00:00Z");
  const times = [
    time([["Asha", "Ravi"]]),
    { ...time([]), slot_id: "empty" },
    { ...time([["Mira", "Dev"]]), slot_id: "later", starts_at: "2027-01-05T13:30:00Z" },
    { ...time([["Nia", "Om"]]), slot_id: "far", starts_at: "2027-01-12T13:30:00Z" },
  ];
  assert.deepEqual(
    comingTables(times, now).map((t) => [t.slot_id, t.today]),
    [
      ["s", true],
      ["later", false],
    ],
  );
});

test("says what closing days did", () => {
  assert.equal(closedWords(0, 0), "There was nothing to take off on those days.");
  assert.equal(closedWords(1, 0), "1 time is off the list. Nobody was booked on them.");
  assert.match(closedWords(14, 2), /^14 times are off the list\. 2 dates were on them/);
  assert.match(datesError("invalid_days")!, /31 days/);
});
