import assert from "node:assert/strict";
import { test } from "node:test";
import type { PartnerEvent } from "../rpc/partners.ts";
import {
  changedTerms,
  changeState,
  doorState,
  eventFromForm,
  eventProblems,
  formValues,
  groupEvents,
  guestName,
  isCancellable,
  isEditable,
  needsChanges,
  picksWords,
  savedAs,
  splitWords,
} from "./events.ts";

const now = new Date("2027-01-01T06:00:00Z");

const form = (values: Record<string, string> = {}) => {
  const data = new FormData();
  const all = {
    title: " Sunday run ",
    description: "Five easy kilometres.\r\nThen coffee.",
    date: "2027-01-02",
    start: "18:30",
    end: "21:30",
    venue_id: "cbe1a4cb-1732-42f0-8e68-13c189864c9b",
    capacity: "20",
    age_min: "24",
    age_max: "",
    women_share: "50",
    price: "199.50",
    ...values,
  };
  for (const [name, value] of Object.entries(all)) data.set(name, value);
  return data;
};

const save = (values?: Record<string, string>, submit = true) =>
  eventFromForm(form(values), { submit, now });

test("turns the form into the keys partner_event_save takes, in Indian time", () => {
  const { event, wrong } = save();
  assert.deepEqual(wrong, []);
  assert.deepEqual(event, {
    title: "Sunday run",
    description: "Five easy kilometres.\nThen coffee.",
    starts_at: "2027-01-02T13:00:00.000Z",
    ends_at: "2027-01-02T16:00:00.000Z",
    venue_id: "cbe1a4cb-1732-42f0-8e68-13c189864c9b",
    capacity: 20,
    age_min: 24,
    age_max: null,
    target_women_share: 0.5,
    price_paise: 19950,
  });
});

test("an end before the start is the next day", () => {
  assert.equal(save({ start: "22:00", end: "01:00" }).event.ends_at, "2027-01-02T19:30:00.000Z");
});

test("an empty share means no balance rule, and an empty price is free", () => {
  const { event, wrong } = save({ women_share: "", price: "" });
  assert.deepEqual(wrong, []);
  assert.equal(event.target_women_share, null);
  assert.equal(event.price_paise, 0);
});

test("names what is wrong, by the database's field names", () => {
  const { wrong } = save({
    title: "x",
    date: "2026-12-01",
    end: "18:30",
    capacity: "1",
    age_min: "30",
    age_max: "20",
    women_share: "120",
    price: "20000",
  });
  assert.deepEqual(wrong, [
    "title",
    "starts_at",
    "ends_at",
    "capacity",
    "age_max",
    "target_women_share",
    "price_paise",
  ]);
  assert.deepEqual(save({ date: "2027-09-01" }).wrong, ["starts_at"]);
});

test("a café is only needed to send it for approval", () => {
  assert.deepEqual(save({ venue_id: "" }).wrong, ["venue_id"]);
  assert.deepEqual(save({ venue_id: "" }, false).wrong, []);
});

test("points each problem at its input", () => {
  const { problems, inputs } = eventProblems(["starts_at", "price_paise", "title"]);
  assert.equal(problems.length, 3);
  assert.deepEqual(inputs, ["date", "start", "price", "title"]);
});

const event = (over: Partial<PartnerEvent> = {}): PartnerEvent => ({
  event_id: "e",
  title: "Run",
  description: null,
  image_path: null,
  starts_at: "2027-01-02T13:00:00Z",
  ends_at: "2027-01-02T16:00:00Z",
  venue_id: null,
  venue_name: null,
  capacity: 20,
  age_min: null,
  age_max: null,
  target_women_share: 0.5,
  price_paise: 0,
  status: "draft",
  review_note: null,
  change: null,
  counts: { going: 0, waitlisted: 0, checked_in: 0, women: null, men: null, nonbinary: null },
  picks: null,
  ...over,
});

test("starts the edit form with the stored event, in Indian time", () => {
  const values = formValues(event({ price_paise: 19950, target_women_share: 0.4 }));
  assert.deepEqual(
    [values.date, values.start, values.end, values.women_share, values.price],
    ["2027-01-02", "18:30", "21:30", "40", "199.5"],
  );
  assert.equal(formValues(event({ target_women_share: null })).women_share, "");
  assert.equal(formValues().women_share, "50");
});

test("groups what needs the host first", () => {
  const groups = groupEvents([
    event({ event_id: "past", status: "past" }),
    event({ event_id: "live", status: "live" }),
    event({ event_id: "back", review_note: "Say where to meet." }),
    event({ event_id: "draft" }),
    event({ event_id: "wait", status: "waiting_approval" }),
    event({ event_id: "off", status: "cancelled", review_note: "old" }),
  ]);
  assert.deepEqual(
    groups.map((g) => [g.title, g.events.map((e) => e.event_id).join()]),
    [
      ["Needs changes", "back"],
      ["Drafts", "draft"],
      ["Waiting for approval", "wait"],
      ["Live", "live"],
      ["Past", "past"],
      ["Cancelled", "off"],
    ],
  );
});

test("opens the door two hours before, for approved events, until the end", () => {
  const live = event({ status: "live" });
  const at = (iso: string) => doorState(live, new Date(iso));
  assert.deepEqual(at("2027-01-02T10:59:00Z"), { state: "early", opens: "4:30 PM" });
  assert.equal(at("2027-01-02T11:00:00Z").state, "open");
  assert.equal(at("2027-01-02T16:00:00Z").state, "over");
  assert.equal(doorState(event(), now).state, "not_live");
  assert.equal(isCancellable(live, new Date("2027-01-02T15:00:00Z")), true);
  assert.equal(isCancellable(live, new Date("2027-01-02T16:00:00Z")), false);
  assert.equal(isCancellable(event({ status: "cancelled" }), now), false);
});

test("says only what the database sent about guests", () => {
  assert.equal(splitWords(event().counts), "Shown once 5 people are going");
  assert.equal(
    splitWords({ ...event().counts, women: 1, men: 4, nonbinary: 0 }),
    "1 woman, 4 men",
  );
  assert.match(picksWords(null), /picks close/);
  assert.match(picksWords({ made: 3, mutual: null }), /hidden when fewer than 5/);
  assert.equal(picksWords({ made: 6, mutual: 2 }), "6 guests made picks; 2 mutual");
  assert.equal(guestName({ first_name: "Priya", initial: "S" }), "Priya S.");
  assert.equal(guestName({ first_name: "Priya", initial: null }), "Priya");
});

const change = {
  status: "draft" as const,
  title: "Run",
  description: null,
  image_path: null,
  starts_at: "2027-01-02T13:30:00Z",
  ends_at: "2027-01-02T16:00:00Z",
  venue_id: null,
  venue_name: null,
  capacity: 30,
  age_min: null,
  age_max: null,
  target_women_share: 0.5,
  price_paise: 0,
};

test("edits a live event until it starts, from the change being written", () => {
  const live = event({ status: "live", change });
  assert.equal(isEditable(live, new Date("2027-01-02T12:59:00Z")), true);
  assert.equal(isEditable(live, new Date("2027-01-02T13:00:00Z")), false);
  assert.equal(isEditable(event({ status: "past" }), now), false);
  assert.deepEqual([formValues(live).start, formValues(live).capacity], ["19:00", "30"]);
  assert.deepEqual(
    changedTerms(live).map(([label]) => label),
    ["When", "Places"],
  );
  assert.deepEqual(changedTerms(event({ status: "live" })), []);
});

test("says where a change to a live event has got to", () => {
  const refused = event({ status: "live", change, review_note: "Too early." });
  assert.equal(needsChanges(refused), true);
  assert.equal(changeState(refused)?.label, "Change needs work");
  assert.equal(changeState(event({ status: "live", change }))?.label, "Change not sent");
  assert.equal(
    changeState(event({ status: "live", change: { ...change, status: "waiting_approval" } }))?.label,
    "Change waiting for approval",
  );
  assert.equal(changeState(event({ status: "live" })), null);
  assert.deepEqual(
    groupEvents([refused]).map((g) => g.title),
    ["Needs changes"],
  );
  assert.equal(savedAs(event({ status: "live" }), true), "applied");
  assert.equal(savedAs(refused, false), "change_saved");
  assert.equal(savedAs(event({ status: "waiting_approval" }), true), "submitted");
});

test("takes prices and shares as people write them", () => {
  const price = (text: string) => save({ price: text }).event.price_paise;
  for (const [text, paise] of [
    ["₹200", 20000],
    ["200/-", 20000],
    ["Rs. 200", 20000],
    ["1,000", 100000],
    ["₹ 1,500.50", 150050],
    ["Free", 0],
  ] as const) {
    assert.equal(price(text), paise, text);
    assert.deepEqual(save({ price: text }).wrong, [], text);
  }
  assert.deepEqual(save({ price: "1,5" }).wrong, ["price_paise"]);
  assert.deepEqual(save({ price: "200 to 300" }).wrong, ["price_paise"]);
  assert.equal(save({ women_share: "50%" }).event.target_women_share, 0.5);
  assert.equal(save({ women_share: "40 percent" }).event.target_women_share, 0.4);
  assert.deepEqual(save({ women_share: "half" }).wrong, ["target_women_share"]);
});

test("no event is for people too young to join", () => {
  assert.deepEqual(save({ age_min: "18", age_max: "20" }).wrong, ["age_min", "age_max"]);
  assert.deepEqual(save({ age_min: "21", age_max: "" }).wrong, []);
  assert.deepEqual(eventFromForm(form({ age_min: "22" }), { submit: true, now, minAge: 23 }).wrong, [
    "age_min",
  ]);
  assert.match(eventProblems(["age_min"], 23).problems[0]!, /23 to 99.*Nobody under 23/);
});

test("a very long price or share is refused at once", () => {
  // Matching these took seconds, during which the server answered nobody.
  const spaced = `1${" ".repeat(100_000)}x`;
  const from = performance.now();
  const { wrong } = save({ price: spaced, women_share: spaced });
  assert.ok(performance.now() - from < 500);
  assert.deepEqual(wrong, ["target_women_share", "price_paise"]);
});
