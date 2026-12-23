import assert from "node:assert/strict";
import { test } from "node:test";
import { deleteProblem, indianMobile, sendProblem, verifyProblem } from "./delete-account.ts";

test("takes an Indian mobile however it is typed, and nothing else", () => {
  for (const typed of ["9800000001", "+91 98000 00001", "91-9800000001", "098000 00001"]) {
    assert.equal(indianMobile(typed), "+919800000001", typed);
  }
  // Ten digits starting 91 are a number, not a country code.
  assert.equal(indianMobile("9100000001"), "+919100000001");
  for (const typed of ["", "12345", "5800000001", "+1 415 555 0100", "98000000011"]) {
    assert.equal(indianMobile(typed), null, typed);
  }
});

test("does not say whether a number has an account", () => {
  assert.equal(sendProblem({ status: 422, code: "otp_disabled" }), null);
  assert.match(sendProblem({ status: 429 })!, /hour/);
  assert.match(sendProblem({ status: 403 })!, /Write to us/);
  assert.match(sendProblem({ status: 500 })!, /couldn't send/);
});

test("explains a refused code and a refused deletion", () => {
  assert.match(verifyProblem({ status: 403, code: "otp_expired" }), /wrong or has run out/);
  assert.match(verifyProblem({ status: 429 }), /15 minutes/);
  assert.match(deleteProblem("account_closed"), /closed/);
  assert.match(deleteProblem("anything_else"), /Try again/);
  assert.match(deleteProblem("toString"), /Try again/);
});
