import assert from "node:assert/strict";
import { test } from "node:test";
import {
  appShowsMessages,
  auditNote,
  auditWords,
  canLift,
  noShowWords,
  paiseFrom,
  refundable,
  stateWords,
} from "./members.ts";

test("rupees typed by a person become paise, or nothing", () => {
  assert.equal(paiseFrom("399"), 39900);
  assert.equal(paiseFrom(" ₹ 199.5 "), 19950);
  assert.equal(paiseFrom("0.05"), 5);
  for (const bad of ["", "0", "-5", "1,000", "39.999", "abc", "1e3"]) {
    assert.equal(paiseFrom(bad), null, bad);
  }
});

test("only captured money can be returned", () => {
  assert.equal(refundable("captured"), true);
  assert.equal(refundable("partially_refunded"), true);
  assert.equal(refundable("refunded"), false);
  assert.equal(refundable("created"), false);
});

test("states and history read as words", () => {
  assert.equal(stateWords("profile_submitted"), "Profile waiting for review");
  assert.equal(auditWords("member_banned"), "Banned");
  assert.equal(auditWords("report_viewed"), "report viewed");
  assert.equal(auditNote({ reason: "Asked for money" }), "Asked for money");
  assert.equal(auditNote({ text: "Hello" }), "Hello");
  assert.equal(auditNote({ found: 2 }), null);
  assert.equal(auditNote(null), null);
});

test("messages can be read once someone has finished joining", () => {
  for (const state of ["approved", "active", "paused"]) assert.equal(appShowsMessages(state), true);
  for (const state of ["phone_verified", "id_verified", "rejected", "banned"]) {
    assert.equal(appShowsMessages(state), false, state);
  }
});

test("only a no-show that stands can be taken back", () => {
  assert.equal(canLift({ outcome: "penalty" }), true);
  assert.equal(canLift({ outcome: "upheld" }), true);
  assert.equal(canLift({ outcome: "lifted" }), false);
  assert.equal(canLift({ outcome: "disputed" }), false);
  assert.match(noShowWords("disputed"), /safety/);
  assert.equal(auditWords("penalty_lifted"), "No-show penalty taken back");
  assert.equal(auditWords("member_deletion_ordered"), "Account deletion ordered");
});
