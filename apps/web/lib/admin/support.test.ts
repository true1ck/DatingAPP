import assert from "node:assert/strict";
import { test } from "node:test";
import {
  deliveryWords,
  inSupportView,
  mayCloseUnanswered,
  supportError,
  supportNotice,
  topicWords,
} from "./support.ts";

test("says whether a reply reached them", () => {
  assert.equal(deliveryWords({ push: "seen", email: "delivered" }), "seen in the app, emailed");
  assert.match(deliveryWords({ push: "no_phone", email: null }), /no phone to notify/);
  assert.equal(deliveryWords({ push: null, email: "not_delivered" }), "the email failed");
  assert.equal(deliveryWords(null), "");
  // A web member is told by text: staff are not left thinking nothing reached them.
  assert.equal(
    deliveryWords({ push: "no_phone", text: "sent", email: null }),
    "texted to say there is a message",
  );
  assert.equal(
    deliveryWords({ push: "no_phone", text: "failed", email: "delivered" }),
    "the text failed, emailed",
  );
});

test("an unanswered grievance can't be closed without a reply", () => {
  const due = "2026-12-25T00:00:00Z";
  assert.equal(mayCloseUnanswered({ topic: "grievance", respond_by: due }), false);
  assert.equal(mayCloseUnanswered({ topic: "grievance", respond_by: null }), true);
  assert.equal(mayCloseUnanswered({ topic: "help", respond_by: due }), true);
});

test("turns only known codes into words and keeps the server's order", () => {
  assert.match(supportError("replied_meanwhile")!, /arrived while you were writing/);
  assert.equal(supportError("<i>"), "That didn't work. Try again.");
  assert.equal(supportNotice("closed_only"), "Closed without a reply.");
  assert.equal(supportNotice("constructor"), null);
  const items = [{ topic: "safety" }, { topic: "help" }, { topic: "payment" }];
  assert.deepEqual(inSupportView(items, "other"), items.slice(1));
});

test("an appeal is named and has its own list", () => {
  assert.equal(topicWords("appeal"), "Appeal");
  const items = [{ topic: "appeal" }, { topic: "help" }];
  assert.deepEqual(inSupportView(items, "appeal"), items.slice(0, 1));
  assert.deepEqual(inSupportView(items, "other"), items.slice(1));
});

