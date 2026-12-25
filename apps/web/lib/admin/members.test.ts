import assert from "node:assert/strict";
import { test } from "node:test";
import {
  actorWords,
  appShowsMessages,
  auditNote,
  auditWords,
  cancelledWords,
  canLift,
  datesLostWords,
  entryDate,
  erasureWaits,
  exportEffect,
  goneWords,
  noShowWords,
  paiseFrom,
  shownState,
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
  assert.equal(
    auditWords("penalty_lifted", { note: "a", date_id: "d1" }),
    "No-show penalty taken back",
  );
  assert.equal(auditWords("penalty_lifted", { note: "a", date_id: null }), "Booking pause lifted");
  assert.equal(auditWords("member_deletion_ordered"), "Account deletion ordered");
});

test("a suspended or refused member is not also called active", () => {
  assert.equal(shownState({ state: "active" }), "Active");
  assert.equal(shownState({ state: "active", suspended: true }), null);
  assert.equal(shownState({ state: "rejected", refused: true }), null);
});

test("the history says who copied, deleted and cancelled, and which date", () => {
  const none = new Map<string, string>();
  assert.equal(actorWords({ actor_id: "s", actor_kind: "staff", by: "s@x.test" }, "me", none), "by s@x.test");
  assert.equal(actorWords({ actor_id: "me", actor_kind: "staff", by: "me@x.test" }, "me", none), "by you");
  assert.equal(actorWords({ actor_id: "s", actor_kind: "staff" }, "me", none), "by staff");
  assert.equal(actorWords({ actor_id: null, actor_kind: "system" }, "me", none), "automatically");
  for (const action of ["export_made", "export_downloaded", "account_deleted", "date_cancelled"]) {
    assert.notEqual(auditWords(action), action.replaceAll("_", " "), action);
  }
  assert.match(
    entryDate({ date: { starts_at: "2027-01-02T13:30:00Z", venue_name: "Chai", with: { id: "r", first_name: "Ravi" } } })!,
    /at Chai with Ravi$/,
  );
  assert.equal(entryDate({}), null);
  assert.equal(
    cancelledWords({ cancelled_by: null, cancel_note: "Wrong cafe" }),
    "Staff cancelled it: Wrong cafe",
  );
  assert.equal(cancelledWords({ cancelled_by: { id: "r", first_name: "Ravi" }, cancel_note: null }), "Cancelled by Ravi.");
  assert.equal(cancelledWords({ cancelled_by: null, cancel_note: null }), null);
});

test("a date with an account since erased still reads as one", () => {
  const meta = { cancel_kind: "account", status: "cancelled" };
  assert.match(auditWords("date_with_closed_account", meta), /other person's account was closed/);
  assert.equal(auditWords("date_with_closed_account", { status: "completed" }), "A date with an account since erased");
  assert.match(
    entryDate({ date: { starts_at: "2027-01-02T13:30:00Z", venue_name: "Chai" } })!,
    /at Chai$/,
  );
  assert.equal(
    cancelledWords({ cancelled_by: null, cancel_note: null, closed_account: "other" }),
    "The other person's account was closed.",
  );
});

test("a copy says who will get it before it is asked for", () => {
  assert.match(exportEffect("active"), /download it in the app/);
  assert.match(exportEffect("active"), /number has changed/);
  for (const state of ["banned", "deleted"]) assert.match(exportEffect(state), /an owner downloads it/);
});

test("deleting an account says which dates go with it", () => {
  const now = new Date("2027-01-01T00:00:00Z");
  const date = {
    date_id: "d",
    status: "booked",
    starts_at: "2027-01-02T13:30:00Z",
    venue_name: "Chai",
    cancel_kind: null,
    cancelled_at: null,
    cancelled_by: null,
    cancel_note: null,
    with: { id: "r", first_name: "Ravi" },
  };
  assert.equal(datesLostWords([], now), "");
  assert.equal(datesLostWords([{ ...date, status: "cancelled" }], now), "");
  assert.equal(datesLostWords([{ ...date, starts_at: "2026-12-30T13:30:00Z" }], now), "");
  assert.match(datesLostWords([date], now), /^Their date \(Sat 2 Jan, 7:00 PM with Ravi\) is cancelled/);
  assert.match(
    datesLostWords([date, { ...date, status: "pending_slot", starts_at: null }], now),
    /^Their 2 dates \(.*no time yet with Ravi\) are cancelled.*does not bring a date back/,
  );
});

test("an account closed as under age is not said to be coming back", () => {
  const now = new Date("2026-12-25T06:00:00Z");
  const held = { erase_after: "2026-12-25T05:00:00Z", erasing: true, erasure_held: true, closed_underage: true };
  assert.equal(stateWords("deleted", true), "Closed as under age");
  assert.equal(shownState({ state: "deleted", closedUnderage: true }), "Closed as under age");
  assert.equal(erasureWaits(held, now), true);
  const words = goneWords(held, now);
  assert.match(words, /closed as under age.*can't sign in or take it back.*erased once no safety case/);
  assert.doesNotMatch(words, /by signing in|This account was deleted/);
  assert.match(goneWords({ ...held, erasure_held: false }, now), /It is being erased\./);

  // Their own deletion: theirs to take back until erasure begins.
  const own = { erase_after: "2027-01-24T05:00:00Z", erasing: false, erasure_held: false, closed_underage: false };
  assert.match(goneWords(own, now), /Until it is erased on .*, they can take it back by signing in\./);
  assert.match(goneWords({ ...own, erasing: true }, now), /being erased and can't be taken back/);
  // Held for a date under way, with the day already past: no date to promise.
  const due = { ...own, erase_after: "2026-12-24T05:00:00Z", erasure_held: true };
  assert.match(goneWords(due, now), /Until it is erased they can take it back.*Erasing waits until/);
  // A date under way long before the day doesn't hold anything yet.
  assert.equal(erasureWaits({ ...own, erasure_held: true }, now), false);
});

test("the history doesn't say a person's doing was automatic", () => {
  const none = new Map<string, string>();
  for (const action of ["date_with_closed_account", "underage_refused"]) {
    assert.equal(actorWords({ action, actor_id: null, actor_kind: "system" }, "me", none), "", action);
  }
  assert.equal(actorWords({ action: "no_show_penalty", actor_id: null, actor_kind: "system" }, "me", none), "automatically");
  assert.equal(auditWords("member_verified"), "Identity check passed on a call");
  assert.equal(auditWords("verification_refused"), "Identity check failed on a call");
  assert.equal(auditWords("date_time_closed", { by_kind: "partner" }), "The café closed their time");
  assert.equal(auditWords("date_time_closed", { by_kind: "staff" }), "Their time was taken off sale");
  assert.equal(actorWords({ action: "date_time_closed", actor_id: null, actor_kind: "partner" }, "me", none), "");
  assert.equal(actorWords({ action: "date_time_closed", actor_id: "me", actor_kind: "staff" }, "me", none), "by you");
});
