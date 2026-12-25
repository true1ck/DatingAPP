import assert from "node:assert/strict";
import { test } from "node:test";
import {
  closedWords,
  closesAnything,
  closingWords,
  comingTables,
  datesError,
  datesNotice,
  onIt,
  splitTimes,
  takeOffWords,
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
  assert.equal(onIt(time([["Asha", "Ravi"]], 1)), "Asha and Ravi · and 1 more being booked");
  assert.equal(onIt(time([], 2)), "being booked");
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

test("says what closing days or a time will do, before it is done", () => {
  const lines = closingWords({ times: 4, booked: 2, being_booked: 1 }, "2027-01-02", "2027-01-03");
  assert.equal(lines[0], "This takes off 4 times: Saturday 2 January to Sunday 3 January.");
  assert.match(lines[1]!, /^2 booked dates will be cancelled/);
  assert.match(lines[2]!, /^1 date still being booked/);
  assert.match(lines[3]!, /can't undo/);
  assert.equal(closingWords({ times: 1, booked: 0, being_booked: 0 }, "2027-01-02", "2027-01-02").length, 3);
  assert.match(takeOffWords(time([["Asha", "Ravi"]], 1)), /1 booked date and 1 date still being booked.*can't undo/);
  assert.match(takeOffWords(time([])), /^Nobody is on this time/);
});

test("closing days says what becomes of the events on them", () => {
  const event = {
    event_id: "e",
    title: "Board games",
    host: "Games Club",
    venue: "Corner",
    starts_at: "2027-01-02T05:30:00Z",
    ends_at: "2027-01-02T14:30:00Z",
    own: false,
  };
  const held = { times: 0, booked: 0, being_booked: 0, events: [event] };
  assert.equal(closesAnything(held), true);
  assert.equal(closesAnything({ ...held, events: [{ ...event, own: true }] }), false);
  const lines = closingWords(held, "2027-01-02", "2027-01-02").join(" ");
  assert.match(lines, /^No first-date times/);
  assert.match(lines, /“Board games” by Games Club is listed at Corner .*11:00 AM to 8:00 PM.*takes no new names/);
  assert.match(
    closingWords({ times: 1, booked: 0, being_booked: 0, events: [{ ...event, own: true }] }, "2027-01-02", "2027-01-02")
      .join(" "),
    /Your own event .* stays as it is/,
  );
  assert.equal(closedWords(0, 0, 1), "Another host's event takes no new names: the host and Mila have been told.");
  assert.match(closedWords(3, 0, 2), /^3 times are off .* 2 events by other hosts take no new names/);
});
