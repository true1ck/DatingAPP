import assert from "node:assert/strict";
import { test } from "node:test";
import {
  aboutTheMember,
  decisionEffect,
  editError,
  flagWords,
  identityChecks,
  itemText,
  photoWords,
  READY_REASONS,
  readyReason,
  reviewError,
  type ModerationItem,
} from "./review.ts";

test("shows its own words for known codes and nothing from the address bar", () => {
  assert.equal(reviewError("not_allowed"), "Your role can't do this.");
  assert.equal(reviewError("Send your password to…"), "That didn't work. Try again.");
  assert.equal(reviewError(undefined), null);
});

test("puts the identity check in words and marks what needs a look", () => {
  const checks = identityChecks({
    status: "pending",
    liveness_passed: true,
    name_match: false,
    face_match_score: 0.934,
  });
  assert.deepEqual(
    checks.map((c) => [c.result, c.concern]),
    [["pending", true], ["Passed", false], ["Doesn't match", true], ["93% alike", false]],
  );
  assert.equal(identityChecks(null)[0]?.concern, true);
});

test("only offers its own reasons, never text from the address bar", () => {
  assert.match(readyReason("face"), /face is clear/);
  assert.equal(readyReason("<b>hello</b>"), "");
  assert.equal(readyReason("toString"), "");
  assert.ok(READY_REASONS.every((r) => r.text.length >= 5 && r.text.length <= 500));
});

test("names flags and photo checks, including ones it hasn't seen", () => {
  assert.equal(flagWords("name_mismatch"), "Name doesn't match the ID");
  assert.equal(flagWords("something_new"), "something new");
  assert.equal(
    photoWords({ id: "1", path: "p", position: 0, moderation: "pending", has_face: false, matches_selfie: null }),
    "Not yet approved · no face found",
  );
});

const queued = (item_type: string, fields: Partial<ModerationItem>): ModerationItem => ({
  queue_id: "q",
  item_type,
  user_id: "u",
  reason: "note_check",
  created_at: "2026-12-23T10:00:00Z",
  first_name: "Asha",
  job_title: null,
  company: null,
  education: null,
  photo_path: null,
  photos: null,
  prompt_answer: null,
  note_text: null,
  message_text: null,
  message_context: null,
  ...fields,
});

test("shows the words of each queued item, and nothing for what it can't show", () => {
  assert.equal(itemText(queued("note", { note_text: "Loved your answer." })), "Loved your answer.");
  assert.equal(itemText(queued("prompt", { prompt_answer: "Sunday dosas." })), "Sunday dosas.");
  assert.equal(itemText(queued("profile", { job_title: "Nurse", company: "City" })), "Nurse · City");
  assert.equal(itemText(queued("note", { job_title: "Nurse" })), null);
  assert.equal(itemText(queued("message", { message_text: "Send it to me." })), "Send it to me.");
  assert.equal(itemText(queued("message", { note_text: "hidden" })), null);
  assert.equal(itemText(queued("voice", { note_text: "hidden" })), null);
  assert.equal(editError("reason_required"), "Give a reason for rejecting it.");
});

test("says what deciding about a chat message does", () => {
  assert.match(decisionEffect(queued("message", { reason: "chat_hold" }))!, /Not delivered yet/);
  assert.match(decisionEffect(queued("message", { reason: "ai_screen" }))!, /Already delivered/);
  assert.equal(decisionEffect(queued("prompt", {})), null);
  assert.equal(flagWords("chat_hold"), "Asks for money and says where to send it");
});

test("a flag about the member can be cleared with nothing to show", () => {
  const flagged = queued("profile", { reason: "did_not_match_photos" });
  assert.equal(aboutTheMember(flagged), true);
  assert.equal(aboutTheMember(queued("profile", { reason: "similar_to_banned" })), true);
  assert.equal(aboutTheMember(queued("profile", { reason: "profile_text_edited" })), false);
  assert.equal(aboutTheMember(queued("photo", { reason: "similar_to_banned" })), false);
  assert.match(decisionEffect(flagged)!, /takes them out of matching/);
});
