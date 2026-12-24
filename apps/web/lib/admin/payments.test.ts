import assert from "node:assert/strict";
import { test } from "node:test";
import {
  paymentStateWords,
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

test("a refund counts from the moment it is made", () => {
  const paid = (refunds: [number, string][], status = "captured") =>
    paymentStateWords({
      status,
      amount_paise: 39900,
      refunds: refunds.map(([amount_paise, state], i) => ({
        refund_id: String(i),
        amount_paise,
        status: state,
        reason: "support",
        note: null,
        created_at: "2026-12-01T00:00:00Z",
      })),
    });
  assert.equal(paid([]), "Paid");
  assert.equal(paid([[39900, "pending"]]), "Refund on its way");
  assert.equal(paid([[10000, "pending"]]), "Part refund on its way");
  assert.equal(paid([[10000, "processed"]], "partially_refunded"), "Partly refunded");
  assert.equal(paid([[39900, "processed"]], "refunded"), "Refunded");
  assert.equal(paid([[39900, "failed"]]), "Paid");
});
