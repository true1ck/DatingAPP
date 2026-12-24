import assert from "node:assert/strict";
import { test } from "node:test";
import {
  holderWords,
  noShowDecision,
  categoryWords,
  dateStateWords,
  dueWords,
  helpWords,
  outcomeWords,
  resolutionWords,
  startsWords,
  inView,
  queueView,
  reportActions,
  reportReference,
  safetyError,
  safetyNotice,
  telUrl,
} from "./safety.ts";

const item = (kind: "report" | "checkin", category: string) => ({ item: kind, category });
const queue = [
  item("checkin", "need_help"),
  item("report", "scam"),
  item("report", "no_show"),
  item("checkin", "missed"),
];

test("the queue splits into incidents, reports and disputed no-shows, keeping its order", () => {
  assert.deepEqual(inView(queue, "all"), queue);
  assert.deepEqual(inView(queue, "incidents").map((i) => i.category), ["need_help", "missed"]);
  assert.deepEqual(inView(queue, "reports").map((i) => i.category), ["scam"]);
  assert.deepEqual(inView(queue, "no-shows").map((i) => i.category), ["no_show"]);
  assert.equal(queueView("incidents"), "incidents");
  assert.equal(queueView("toString"), "all");
});

test("deadlines say how long is left or how late it is", () => {
  const now = new Date("2026-12-23T12:00:00Z");
  assert.equal(dueWords("2026-12-23T12:15:00Z", now), "answer due in 15 min");
  assert.equal(dueWords("2026-12-23T11:00:00Z", now), "1 h late");
});

test("categories and references read as the member sees them", () => {
  assert.equal(categoryWords("need_help"), "Asked for help");
  assert.equal(categoryWords("something_new"), "something new");
  assert.equal(reportReference("30566aec-06e2-4d5b-b7f5-1758ba1ce4ec"), "R-30566AEC");
  assert.equal(telUrl("+91 98198-76543"), "tel:+919819876543");
});

test("only known codes become words", () => {
  assert.match(safetyError("already_closed")!, /already closed/);
  assert.equal(safetyError("<script>"), "That didn't work. Try again.");
  assert.equal(safetyNotice("toString"), null);
  assert.deepEqual(
    reportActions.map((a) => a.action),
    ["dismiss", "warn", "suspend", "ban"],
  );
});

test("a cancelled date is never shown as still on", () => {
  const reported = "2026-12-24T10:00:00Z";
  const cancelled = (at: string | null) =>
    dateStateWords({ status: "cancelled", cancelled_at: at }, reported);
  assert.equal(cancelled("2026-12-24T10:00:01Z"), "Cancelled when this was reported");
  assert.equal(cancelled("2026-12-23T10:00:00Z"), "Already cancelled when this was reported");
  assert.match(cancelled("2026-12-24T12:00:00Z"), /^Cancelled on /);
  assert.equal(cancelled(null), "Cancelled");
  assert.equal(dateStateWords({ status: "booked", cancelled_at: null }, reported), "Booked");
});

test("a closed report says what was decided in words", () => {
  assert.equal(resolutionWords("dismiss: Nothing to act on."), "Dismissed: Nothing to act on.");
  assert.equal(resolutionWords("no_show lift: Both came."), "No-show claim lifted: Both came.");
  assert.equal(resolutionWords("Closed by the ban: see R-1"), "Closed by the ban: see R-1");
  assert.equal(resolutionWords("constructor: x"), "constructor: x");
});

test("help asked for before a date isn't described as during it", () => {
  const starts = "2026-12-24T13:00:00Z";
  assert.match(helpWords("2026-12-24T12:10:00Z", starts), /before the date/);
  assert.match(helpWords("2026-12-24T13:40:00Z", starts), /during the date/);
  assert.match(helpWords("2026-12-25T09:00:00Z", starts), /after the date/);
  assert.equal(startsWords(starts, new Date("2026-12-24T12:00:00Z")), "Starts");
  assert.equal(startsWords(starts, new Date("2026-12-24T14:00:00Z")), "Started");
  assert.equal(outcomeWords("police"), "Police or emergency services called");
  assert.equal(outcomeWords(null), "Still open");
});

test("a no-show dispute is worded from the claimant's side, whoever raised it", () => {
  const divya = { id: "d", first_name: "Divya" };
  const rohit = { id: "r", first_name: "Rohit" };
  // Rohit is penalised and raised the report; the claim is Divya's.
  const said = noShowDecision({
    reporter: rohit,
    reported: divya,
    no_show: { date_id: "x", claimant_id: "d", outcome: "penalty" },
  });
  assert.equal(said.claim, "Divya says Rohit didn't turn up.");
  assert.equal(said.upholdSummary, "Uphold: Rohit didn't come");
  assert.match(said.upholdEffect, /^Divya's claim stands: Rohit keeps the penalty/);
  assert.match(said.liftEffect, /applied to Rohit is taken back/);

  const fresh = noShowDecision({
    reporter: divya,
    reported: rohit,
    no_show: { date_id: "x", claimant_id: "d", outcome: "disputed" },
  });
  assert.match(fresh.upholdEffect, /Rohit gets no new introductions.*Divya's date pass/s);
  assert.doesNotMatch(fresh.liftEffect, /taken back/);
});

test("a report taken by a colleague says which one", () => {
  const item = { id: "r1", assigned_to: "u2" };
  assert.equal(holderWords(item, "u1", { r1: "sam@mila.test" }), "sam@mila.test is on it");
  assert.equal(holderWords(item, "u2", {}), "You're on it");
  assert.equal(holderWords(item, "u1", {}), "Someone is on it");
});
