import assert from "node:assert/strict";
import { test } from "node:test";
import {
  canStillSend,
  formatParts,
  holdTime,
  introducible,
  isTestRun,
  matchError,
  matchNotice,
  medianScore,
  miniProfile,
  nameQuery,
  PAGE_SIZE,
  pageOf,
  partnersFor,
  peopleIn,
  runRequest,
  type MiniProfile,
  type ReviewPair,
} from "./matches.ts";

test("only known codes and numbers reach the page", () => {
  assert.equal(matchError(undefined), null);
  assert.equal(matchError("<b>hi</b>"), "That didn't work. Try again.");
  assert.equal(matchNotice("sent", "12"), "Sent to 12 members.");
  assert.equal(matchNotice("sent", "<script>"), "Sent to 0 members.");
  assert.equal(matchNotice("hello", "1"), null);
});

test("pages stay in range", () => {
  const items = Array.from({ length: PAGE_SIZE + 3 }, (_, i) => i);
  assert.deepEqual(pageOf(items, 2), { items: [25, 26, 27], page: 2, pages: 2 });
  assert.equal(pageOf(items, 99).page, 2);
  assert.equal(pageOf(items, Number.NaN).page, 1);
  assert.deepEqual(pageOf([], 1), { items: [], page: 1, pages: 1 });
});

test("score parts read as words", () => {
  assert.equal(formatParts({ nice_to_haves: 1, values: 0.5 }), "nice to haves 1.00 · values 0.50");
  assert.equal(formatParts(undefined), "");
});

test("finds the middle score and the time unreviewed pairs are held", () => {
  assert.equal(medianScore([{ final: 0.9 }, { final: 0.5 }, { final: null }]), 0.7);
  assert.equal(medianScore([{ final: 0.9 }, { final: 0.5 }, { final: 0.8 }]), 0.8);
  assert.equal(medianScore([]), null);
  assert.equal(holdTime("20:00"), "19:30");
  assert.equal(holdTime("00:15"), "23:45");
});

test("a run can be sent until two days after its Thursday, by the Indian date", () => {
  // 18:00 UTC on Saturday is 23:30 in India; an hour later it is Sunday there.
  assert.equal(canStillSend("2026-12-24", new Date("2026-12-26T18:00:00Z")), true);
  assert.equal(canStillSend("2026-12-24", new Date("2026-12-26T19:00:00Z")), false);
  assert.equal(canStillSend("2026-12-31", new Date("2026-12-23T10:00:00Z")), true);
});

const member = (id: string): MiniProfile => ({
  id,
  first_name: id.toUpperCase(),
  gender: "woman",
  age: 28,
  area: null,
  job_title: null,
  intent: null,
  photo_path: null,
  prompts: [],
});

const pair = (intro_id: string, a: string, b: string) =>
  ({ intro_id, a: member(a), b: member(b) }) as ReviewPair;

test("a test run is a manual run over test members", () => {
  assert.deepEqual(runRequest("test", "blr"), { kind: "manual", city_code: "blr", test: true });
  assert.deepEqual(runRequest("weekly", "pnq"), { kind: "weekly", city_code: "pnq" });
  assert.equal(isTestRun({ test: true }), true);
  assert.equal(isTestRun({ test: "true" }), false);
  assert.equal(isTestRun(null), false);
});

test("lists who can be introduced by hand, leaving out pairs already made", () => {
  const people = peopleIn([pair("1", "c", "a"), pair("2", "a", "b"), pair("3", "d", "e")]);
  assert.deepEqual(
    people.map((p) => [p.member.id, p.paired]),
    [["a", ["c", "b"]], ["b", ["a"]], ["c", ["a"]], ["d", ["e"]], ["e", ["d"]]],
  );
  const first = people[0]!;
  const scored = [
    { member: member("e"), final: 0.8, at_cap: true },
    { member: member("b"), final: 0.7, at_cap: false },
    // Scored in the run but in none of its pairs.
    { member: member("z"), final: 0.6, at_cap: false },
  ];
  assert.deepEqual(
    partnersFor(first, scored, people).map((p) => [p.member.id, p.score, p.at_cap]),
    [["e", 0.8, true], ["z", 0.6, false], ["d", null, false]],
  );
});

test("only a first name is looked up, never a number", () => {
  assert.equal(nameQuery("  Anika "), "Anika");
  assert.equal(nameQuery("A"), null);
  assert.equal(nameQuery("98765 43210"), null);
  assert.equal(nameQuery(["Anika"]), null);
});

test("only approved members of the city can be picked from a search", () => {
  const found = (id: string, more = {}) => ({
    id,
    first_name: id,
    age: 30,
    city_code: "pnq",
    state: "active",
    suspended: false,
    is_test: false,
    ...more,
  });
  const all = [
    found("a"),
    found("b", { state: "approved" }),
    found("c", { state: "profile_submitted" }),
    found("d", { suspended: true }),
    found("e", { city_code: "blr" }),
    found("f"),
  ];
  assert.deepEqual(
    introducible(all, "pnq", "f").map((m) => m.id),
    ["a", "b"],
  );
});

test("a looked-up member shows their first approved photo", () => {
  const card = miniProfile({
    id: "a",
    first_name: "Anika",
    age: 28,
    gender: "woman",
    city_code: "pnq",
    area: null,
    job_title: null,
    intent: null,
    photos: [
      { path: "rejected.jpg", moderation: "rejected" },
      { path: "fine.jpg", moderation: "approved" },
    ],
    prompts: [],
  });
  assert.equal(card.photo_path, "fine.jpg");
  assert.equal("city_code" in card, false);
});
