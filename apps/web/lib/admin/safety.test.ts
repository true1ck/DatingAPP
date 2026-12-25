import assert from "node:assert/strict";
import { test } from "node:test";
import {
  actionEffect,
  canReopen,
  holderWords,
  raisedWords,
  noShowDecision,
  saidWords,
  categoryWords,
  dateStateWords,
  dueWords,
  helpWords,
  outcomeWords,
  resolutionWords,
  goneWords,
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
  // Support is given the decision without the note.
  assert.equal(resolutionWords("suspend"), "Suspended");
  assert.equal(resolutionWords("Closed by the ban: see R-1"), "Closed by the ban: see R-1");
  assert.equal(resolutionWords("constructor: x"), "constructor: x");
});

test("help asked for before a date isn't described as during it", () => {
  const starts = "2026-12-24T13:00:00Z";
  assert.match(helpWords("2026-12-24T12:10:00Z", starts), /“Get help now” before the date/);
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

test("an answer to \"you didn't come\" is not read as word about the other", () => {
  assert.equal(saidWords({ showed_up: null, was_there: true }), "Answered that they were there");
  assert.equal(saidWords({ showed_up: null, was_there: false }), "Answered that they couldn't make it");
  assert.equal(saidWords({ showed_up: false, was_there: null }), "Said the other person did not turn up");
});

test("a report taken by a colleague says which one", () => {
  const item = { id: "r1", assigned_to: "u2" };
  assert.equal(holderWords(item, "u1", { r1: "sam@mila.test" }), "sam@mila.test is on it");
  assert.equal(holderWords(item, "u2", {}), "You're on it");
  assert.equal(holderWords(item, "u1", {}), "Someone is on it");
});

test("a report a reviewer sent is not called automatic", () => {
  const staff = { by: "reviewer@x.test", at: "2026-12-24T10:00:00Z" };
  assert.equal(raisedWords({ reporter: null, raised_by_staff: staff }), "From a reviewer (reviewer@x.test)");
  assert.equal(raisedWords({ reporter: null, raised_by_staff: null }), "Raised automatically");
  assert.equal(
    raisedWords({ reporter: { id: "a", first_name: "", phone_e164: null }, raised_by_staff: null }),
    "From Unnamed",
  );
});

test("a decision doesn't promise to tell someone who isn't there, and says it can be reopened", () => {
  const [dismiss, warn] = reportActions;
  const staff = { reporter: null, raised_by_staff: { by: "r@x.test", at: "" } };
  assert.match(actionEffect(dismiss, staff), /reviewer sees that you dismissed it.*reopen/);
  assert.doesNotMatch(actionEffect(warn, staff), /person who raised it/);
  assert.match(actionEffect(dismiss, { reporter: { id: "a", first_name: "A", phone_e164: null } }), /is told we reviewed it.*reopen/);
});

test("a closed report can be reopened unless money or an erasure followed it", () => {
  const reported = { id: "a", first_name: "A", open_reports: 0 };
  assert.equal(canReopen({ status: "dismissed", resolution: "dismiss: x", reported }), true);
  assert.equal(canReopen({ status: "actioned", resolution: "warn: x", reported }), true);
  assert.equal(canReopen({ status: "actioned", resolution: "no_show uphold: x", reported }), false);
  assert.equal(canReopen({ status: "actioned", resolution: "underage: x", reported }), false);
  assert.equal(canReopen({ status: "open", resolution: null, reported }), false);
  assert.equal(canReopen({ status: "dismissed", resolution: "dismiss: x", reported: null }), false);
  assert.equal(resolutionWords("underage: Said she is 19"), "Closed as under age: Said she is 19");
});

test("upholding a claim says what money moves, and no more", () => {
  const people = {
    reporter: { id: "z", first_name: "Zoya" },
    reported: { id: "r", first_name: "Rahul" },
    no_show: { date_id: "d", claimant_id: "z", outcome: "disputed" as const },
  };
  assert.match(noShowDecision(people, 0).upholdEffect, /nothing is paid back/);
  assert.match(noShowDecision(people, 39900).upholdEffect, /date pass \(₹399\) is refunded/);
  assert.equal(safetyNotice("noshow_upheld", "0"), "Upheld. Both are told. No money is refunded by this: what each paid is shown below.");
  assert.match(safetyNotice("noshow_upheld", "39900")!, /₹399 of the date pass is being refunded/);
  assert.equal(safetyNotice("noshow_upheld", "<b>"), "Upheld. Both are told.");
});

test("a report about an erased account says what became of it", () => {
  assert.match(goneWords("underage: Told us"), /closed as under age/);
  assert.equal(goneWords("ban: x"), "The account has since been erased.");
  assert.equal(
    raisedWords({ reporter: null, raised_by_staff: null, by_member: true }),
    "From a member (account since erased)",
  );
});
