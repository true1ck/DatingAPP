import assert from "node:assert/strict";
import { test } from "node:test";
import {
  awaitingReview,
  canStillSend,
  formatParts,
  holdTime,
  holdPassed,
  isTestRun,
  matchError,
  matchNotice,
  notWritten,
  medianScore,
  nameQuery,
  noPairsWords,
  sameNotes,
  wantsWords,
  notStarted,
  PAGE_SIZE,
  pageOf,
  partnersFor,
  peopleIn,
  runRequest,
  runToShow,
  type MiniProfile,
  type RunSummary,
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

test("the cut-off is half an hour before the drop, in India", () => {
  // 19:30 in India is 14:00 UTC.
  assert.equal(holdPassed("2026-12-24", "20:00", new Date("2026-12-24T13:59:00Z")), false);
  assert.equal(holdPassed("2026-12-24", "20:00", new Date("2026-12-24T14:00:00Z")), true);
  // A drop just after midnight is cut off the evening before.
  assert.equal(holdPassed("2026-12-24", "00:15", new Date("2026-12-23T18:20:00Z")), true);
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

const run = (id: string, waiting: number, week_start = "2026-12-24") =>
  ({ id, waiting, week_start }) as RunSummary;
const now = new Date("2026-12-24T08:00:00Z");

test("a later run with nothing to review doesn't hide the pairs that wait", () => {
  const runs = [run("extra", 0), run("weekly", 3)];
  assert.equal(runToShow(runs, new Set(), undefined, false, now), "weekly");
  assert.equal(runToShow(runs, new Set(), "extra", false, now), "extra");
  // Just started: they want to see what it made.
  assert.equal(runToShow(runs, new Set(), undefined, true, now), "extra");
  // A real run before a test one, and nothing that can no longer be sent.
  assert.equal(runToShow([run("t", 2), run("real", 1)], new Set(["t"]), undefined, false, now), "real");
  assert.equal(runToShow([run("new", 0), run("old", 4, "2026-12-10")], new Set(), undefined, false, now), "new");
  assert.deepEqual(awaitingReview([run("old", 4, "2026-12-10")], now), []);
  assert.equal(runToShow([], new Set(), undefined, false, now), undefined);
});

test("says why a run didn't start instead of claiming it did", () => {
  assert.equal(notStarted({ run_id: "r", already_run: true }), "already_run");
  assert.equal(notStarted({ busy: true }), "busy");
  assert.equal(notStarted({ run_id: "r", proposed: 2 }), null);
  assert.equal(notStarted(null), null);
  assert.match(matchError("already_run")!, /Extra run/);
});

test("says who someone wants to meet before a note is written", () => {
  const wants = { interested_in: ["man"], age_min: 27, age_max: 36, age_must: false, problem: null };
  assert.equal(wantsWords(wants), "wants men, 27 to 36");
  assert.equal(
    wantsWords({ ...wants, interested_in: ["woman", "nonbinary"], age_must: true }),
    "wants women and non-binary people, 27 to 36 only",
  );
  assert.equal(wantsWords({ ...wants, age_min: null }), "wants men");
  assert.equal(wantsWords(undefined), "");
});

test("identical notes are a problem only when they are not written to both", () => {
  const both = (note: string) => sameNotes({ note_for_a: note, note_for_b: note });
  // What the engine writes without a model: fit to approve for both.
  assert.equal(both("You both like a good café."), false);
  assert.equal(both("You have enough in common to be worth a conversation."), false);
  assert.equal(both("She loves long walks."), true);
  assert.equal(sameNotes({ note_for_a: "She hikes.", note_for_b: "He cooks." }), false);
  assert.equal(sameNotes({ note_for_a: null, note_for_b: null }), false);
});

test("an empty run says why", () => {
  assert.match(noPairsWords({ pool_size: 0, pairs_considered: 0 }), /profile is approved/);
  assert.match(noPairsWords({ pool_size: 1, pairs_considered: 0 }), /takes two/);
  assert.match(noPairsWords({ pool_size: 2, pairs_considered: 0 }), /None of the 2 members/);
  assert.match(noPairsWords({ pool_size: 9, pairs_considered: 4 }), /^4 possible pairs/);
});

test("new notes that were not written say why", () => {
  const why = notWritten({ rewritten: 0, not_agreed: 1, model_notes: 0 });
  assert.match(matchError(why)!, /has not agreed to the current privacy notice/);
  assert.equal(notWritten({ rewritten: 1, not_agreed: 0, model_notes: 2 }), null);
  // Nothing to write for another reason, or an engine that does not say.
  assert.equal(notWritten({ rewritten: 0, not_agreed: 0 }), null);
  assert.equal(notWritten({ rewritten: 0 }), null);
  assert.equal(notWritten(null), null);
});
