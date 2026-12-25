import assert from "node:assert/strict";
import { test } from "node:test";
import { groupName, groupsBy, overWords, percent, tooYoung, type FairGroup } from "./fairness.ts";

const group = (by: FairGroup["by"], name: string, share: number, over = false): FairGroup => ({
  by,
  group: name,
  eligible: 10,
  missed: share * 10,
  share,
  over,
});

test("groups read as words, worst first", () => {
  const groups = [group("area", "Baner", 0.1), group("gender", "man", 0.5), group("area", "Aundh", 0.4)];
  const now = { eligible: 20, missed: 6, share: 0.3, groups };
  assert.deepEqual(
    groupsBy(now, "area").map((g) => g.group),
    ["Aundh", "Baner"],
  );
  assert.equal(groupName("gender", "man"), "Men");
  assert.equal(groupName("age", "25 to 29"), "25 to 29");
  assert.equal(groupName("area", "constructor"), "constructor");
});

test("shares and the groups over the line are said plainly", () => {
  assert.equal(percent(0.4375), "44%");
  assert.equal(percent(null), "None yet");
  assert.equal(overWords([]), "No group over the line");
  assert.equal(overWords([group("gender", "man", 0.6, true)]), "Men 60%");
});

test("weekly introductions under four weeks old are not judged", () => {
  const now = new Date("2030-03-01T00:00:00Z");
  assert.equal(tooYoung("2030-02-10T00:00:00Z", now), true);
  assert.equal(tooYoung("2030-01-01T00:00:00Z", now), false);
  assert.equal(tooYoung(null, now), false);
});
