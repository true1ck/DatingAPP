import assert from "node:assert/strict";
import { test } from "node:test";
import {
  categoryWords,
  dueWords,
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
