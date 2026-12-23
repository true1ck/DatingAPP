import assert from "node:assert/strict";
import { test } from "node:test";
import {
  paymentStatusWords,
  paymentsPath,
  paymentView,
  problemWords,
  refundReasonWords,
  refundState,
} from "./payments.ts";

test("only the known lists can be asked for", () => {
  assert.equal(paymentView("problem"), "problem");
  assert.equal(paymentView("<script>"), "all");
  assert.equal(paymentView(["captured"]), "all");
  assert.equal(paymentsPath("all"), "/admin/payments");
  assert.equal(paymentsPath("refunded"), "/admin/payments?show=refunded");
});

test("states read as words, and unknown ones still read", () => {
  assert.equal(paymentStatusWords("captured"), "Paid");
  assert.equal(paymentStatusWords("toString"), "toString");
  assert.equal(refundReasonWords("late_payment"), "paid too late");
  assert.equal(refundReasonWords("something_new"), "something new");
  assert.match(problemWords("amount_mismatch"), /Razorpay/);
});

test("a refund that failed or sits for a day is trouble", () => {
  const now = new Date("2026-12-23T12:00:00Z");
  const at = (status: string, created_at: string) => refundState({ status, created_at }, now);
  assert.deepEqual(at("pending", "2026-12-23T11:00:00Z"), { text: "On its way", trouble: false });
  assert.equal(at("pending", "2026-12-22T11:00:00Z").trouble, true);
  assert.equal(at("failed", "2026-12-23T11:00:00Z").trouble, true);
  assert.equal(at("processed", "2026-12-01T11:00:00Z").trouble, false);
});
