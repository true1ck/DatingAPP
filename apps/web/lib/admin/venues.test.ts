import assert from "node:assert/strict";
import { test } from "node:test";
import type { AdminSlot, AdminVenue } from "../rpc/venues.ts";
import {
  addDays,
  canCancel,
  cancelEffect,
  heldWords,
  fieldProblems,
  indianClock,
  indianDay,
  isoWeekday,
  parsePosition,
  pictureType,
  slotArgs,
  slotDays,
  supplyByCity,
  venueError,
  venueFields,
  venueNotice,
} from "./venues.ts";

const form = (values: Record<string, string | string[]>) => {
  const data = new FormData();
  for (const [name, value] of Object.entries(values)) {
    for (const each of [value].flat()) data.append(name, each);
  }
  return data;
};

test("reads days and times in Indian time, whatever the server's zone", () => {
  // 7:30 PM in India is 2 PM UTC; half past midnight is the day before in UTC.
  assert.equal(indianDay("2026-12-24T14:00:00+00:00"), "2026-12-24");
  assert.equal(indianDay("2026-12-23T19:00:00+00:00"), "2026-12-24");
  assert.equal(indianClock("2026-12-24T14:00:00+00:00"), "7:30 PM");
  assert.equal(indianClock("2026-12-23T18:30:00+00:00"), "12 AM");
  assert.equal(addDays("2026-12-31", 1), "2027-01-01");
  assert.equal(isoWeekday("2026-12-24"), 4);
  assert.equal(isoWeekday("2026-12-27"), 7);
});

test("takes a map position as Google Maps copies it", () => {
  assert.deepEqual(parsePosition(" 12.971891, 77.641151 "), { lat: 12.971891, lng: 77.641151 });
  assert.deepEqual(parsePosition("(12.9, 77.6)"), { lat: 12.9, lng: 77.6 });
  assert.deepEqual(parsePosition("https://www.google.com/maps/place/x/@18.55,73.89,17z"), {
    lat: 18.55,
    lng: 73.89,
  });
  assert.equal(parsePosition(""), null);
  assert.equal(parsePosition("Indiranagar"), "invalid");
  assert.equal(parsePosition("12.97"), "invalid");
  assert.equal(parsePosition("120, 77"), "invalid");
});

test("knows a picture by its first bytes", () => {
  assert.equal(pictureType(new Uint8Array([0xff, 0xd8, 0xff, 0xe0]))?.ext, "jpg");
  assert.equal(pictureType(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))?.ext, "png");
  const webp = new TextEncoder().encode("RIFF\0\0\0\0WEBPVP8 ");
  assert.equal(pictureType(webp)?.ext, "webp");
  assert.equal(pictureType(new TextEncoder().encode("<svg onload=alert(1)>")), null);
  assert.equal(pictureType(new Uint8Array()), null);
});

test("collects a café's fields and says which are wrong", () => {
  const good = venueFields(
    form({
      name: " Third Wave ",
      address: "100 Feet Road",
      area_id: "a",
      position: "12.9, 77.6",
      first_date_menu: "",
      is_active: "on",
    }),
  );
  assert.deepEqual(good.wrong, []);
  assert.equal(good.fields.name, "Third Wave");
  assert.equal(good.fields.lat, 12.9);
  assert.equal(good.fields.is_active, true);
  assert.equal(good.fields.is_test, false);
  // A café keeps its world: an edit never sends it.
  assert.equal("is_test" in venueFields(form({ id: "v", is_test: "on" })).fields, false);

  const bad = venueFields(form({ position: "somewhere" }));
  assert.deepEqual(bad.wrong, ["name", "address", "area_id", "position"]);
  assert.equal(fieldProblems(["lat", "lng"]).length, 1);
});

test("turns both times forms into the bulk arguments", () => {
  assert.deepEqual(
    slotArgs(
      form({
        repeat: "weekly",
        days: ["4", "6", "4"],
        time_1: "19:00",
        time_2: "11:30",
        time_3: "",
        from_date: "2026-12-24",
        weeks: "4",
        capacity: "2",
        duration_min: "75",
      }),
    ),
    {
      weekdays: [4, 6],
      times: ["19:00", "11:30"],
      from_date: "2026-12-24",
      weeks: 4,
      capacity: 2,
      duration_min: 75,
    },
  );
  // One time is one week of that weekday: the same call.
  assert.deepEqual(
    slotArgs(
      form({
        repeat: "once",
        from_date: "2026-12-27",
        time_1: "17:00",
        capacity: "1",
        duration_min: "60",
      }),
    ),
    {
      weekdays: [7],
      times: ["17:00"],
      from_date: "2026-12-27",
      weeks: 1,
      capacity: 1,
      duration_min: 60,
    },
  );
  const bad = slotArgs(form({ repeat: "weekly", weeks: "20", capacity: "0", time_1: "7pm" }));
  assert.ok("problems" in bad);
  assert.equal("problems" in bad && bad.problems.length, 6);
});

const slot = (starts_at: string, more: Partial<AdminSlot> = {}): AdminSlot => ({
  id: starts_at,
  starts_at,
  duration_min: 75,
  capacity: 2,
  booked: 0,
  cancelled_at: null,
  ...more,
});

test("groups times by their Indian date and knows which can be cancelled", () => {
  const days = slotDays([
    slot("2026-12-24T05:30:00Z"),
    slot("2026-12-24T13:30:00Z"),
    slot("2026-12-25T13:30:00Z"),
  ]);
  assert.deepEqual(
    days.map((d) => [d.day, d.slots.length]),
    [["2026-12-24", 2], ["2026-12-25", 1]],
  );
  const now = new Date("2026-12-24T10:00:00Z");
  assert.equal(canCancel(slot("2026-12-24T05:30:00Z"), now), false);
  assert.equal(canCancel(slot("2026-12-24T13:30:00Z"), now), true);
  assert.equal(canCancel(slot("2026-12-24T13:30:00Z", { cancelled_at: "x" }), now), false);
});

const venue = (city_code: string, free: number, more: Partial<AdminVenue> = {}) =>
  ({ city_code, free_slots_7d: free, is_active: true, is_test: false, ...more }) as AdminVenue;

test("warns of low supply the way the alert does", () => {
  const cities = [
    { code: "blr", name: "Bengaluru", weekly_matching_open: true },
    { code: "pnq", name: "Pune", weekly_matching_open: false },
  ];
  assert.deepEqual(supplyByCity(cities, []), [
    { code: "blr", name: "Bengaluru", cafes: 0, free: 0, low: true },
  ]);
  const found = supplyByCity(cities, [
    venue("blr", 4),
    venue("blr", 2),
    // Closed and test cafés don't count.
    venue("blr", 50, { is_active: false }),
    venue("pnq", 50, { is_test: true }),
    venue("pnq", 1),
  ]);
  assert.deepEqual(
    found.map((c) => [c.code, c.free, c.low]),
    [["blr", 6, false], ["pnq", 1, true]],
  );
});

test("says what happened from codes and counts only", () => {
  assert.equal(venueError("reason_required"), "Say why, in 5 to 500 characters.");
  assert.equal(venueError("Call this number"), "That didn't work. Try again.");
  assert.equal(venueNotice({ notice: "hello" }), null);
  assert.equal(
    venueNotice({ notice: "added", created: "8", skipped: "1", free: "12" }),
    "Added 8 times. 1 skipped: already there, or in the past. The city now has 12 free places in the next 7 days.",
  );
  assert.equal(venueNotice({ notice: "added", created: "<b>", skipped: "0" }), "Nothing added.");
  assert.match(venueNotice({ notice: "cancelled", moved: "1" })!, /1 date went back/);
  assert.match(cancelEffect(0), /No dates/);
  assert.match(cancelEffect(1), /^1 date is on this time.*Both people are told.*refunded in full/);
  assert.match(cancelEffect(2), /^2 dates are on this time/);
});

test("takes who to tell about bookings, and says which part is wrong", () => {
  const base = { name: "Third Wave", address: "100 Feet Road", area_id: "a" };
  const empty = venueFields(form(base));
  assert.deepEqual(empty.wrong, []);
  assert.equal(empty.fields.partner_id, null);
  const given = venueFields(
    form({ ...base, contact_email: " a@cafe.test ", contact_phone: "+91 98000 00000" }),
  );
  assert.deepEqual(given.wrong, []);
  assert.equal(given.fields.contact_email, "a@cafe.test");
  const bad = venueFields(form({ ...base, contact_email: "nobody", contact_phone: "call me" }));
  assert.deepEqual(bad.wrong, ["contact_email", "contact_phone"]);
  assert.equal(fieldProblems(bad.wrong).length, 2);
});

test("a date that was on a cancelled time is never worded as still having it", () => {
  const moved = { was: "booked", status: "pending_slot", starts_at: null, venue_name: null };
  assert.equal(heldWords(moved), "had booked, moved off; now picking another time");
  const again = { was: "booked", status: "booked", starts_at: "2027-01-02T13:30:00Z", venue_name: "Chai" };
  assert.match(heldWords(again), /^had booked, moved off; now booked for .* at Chai$/);
  assert.equal(
    heldWords({ was: "pending_payment", status: "cancelled", starts_at: null, venue_name: null }),
    "was paying for it, moved off; the date was called off afterwards",
  );
});

test("says why a switched-off partner's café can't be opened", () => {
  assert.match(venueError("partner_off")!, /Switch the partner on first/);
});
