import assert from "node:assert/strict";
import { test } from "node:test";
import {
  deliveryLines,
  hasFailures,
  previewLines,
  previewWarnings,
  seenKey,
  splitPeople,
  type BreachNotice,
  type BreachPreview,
} from "./breach.ts";

const preview: BreachPreview = {
  members: 1200,
  texts: 1200,
  emails: 1,
  devices: 700,
  unmatched: [],
  unmatched_count: 0,
  contact_line: "\n\nQuestions: privacy@example.in",
  sms_template: true,
};

test("a pasted list is split on lines, commas and semicolons", () => {
  assert.deepEqual(splitPeople(" +91 98000 00001\r\na@b.in, c@d.in;\n\n"), [
    "+91 98000 00001",
    "a@b.in",
    "c@d.in",
  ]);
});

test("what will be reached is said in numbers", () => {
  assert.deepEqual(previewLines(preview), [
    "1,200 members will find it in the app.",
    "700 have a phone that takes a notification.",
    "1,200 text messages will be sent.",
    "1 email will be sent, to those who gave an address.",
  ]);
  assert.deepEqual(previewWarnings(preview), []);
});

test("what would go wrong is said first", () => {
  const warnings = previewWarnings({
    ...preview,
    sms_template: false,
    contact_line: "",
    unmatched: ["x@y.in"],
    unmatched_count: 3,
  });
  assert.equal(warnings.length, 3);
  assert.match(warnings[0]!, /SMS_TEMPLATE_BREACH_NOTICE/);
  assert.equal(warnings[2], "3 lines name nobody here: x@y.in and 2 more.");
});

test("only what was shown is sent", () => {
  const key = seenKey("Title", "Words", null, preview);
  assert.equal(seenKey("Title", "Words", null, { ...preview }), key);
  assert.notEqual(seenKey("Title", "Other words", null, preview), key);
  assert.notEqual(seenKey("Title", "Words", ["a@b.in"], preview), key);
  assert.notEqual(seenKey("Title", "Words", null, { ...preview, members: 1201 }), key);
});

const sent: BreachNotice = {
  id: "n",
  subject: "About your data",
  message: "…",
  everyone: true,
  members: 3,
  texts: 3,
  emails: 0,
  at: "2026-01-01T00:00:00Z",
  by: "owner@example.in",
  delivery: {
    read: 1,
    push: { sent: 2, waiting: 0 },
    sms: { sent: 2, failed: 1, waiting: 0, why: ["sms_failed"] },
    email: { sent: 0, failed: 0, waiting: 0, why: [] },
  },
};

test("how far it got, and whether anything failed", () => {
  assert.deepEqual(deliveryLines(sent), [
    "In the app: 3 members, 1 have read it. Notifications delivered: 2.",
    "Texts: 2 sent, 1 failed (the text service refused or did not answer)",
  ]);
  assert.equal(hasFailures(sent), true);
  assert.equal(hasFailures({ ...sent, delivery: null }), false);
  assert.match(deliveryLines({ ...sent, delivery: null })[0]!, /cleared after 90 days/);
});
