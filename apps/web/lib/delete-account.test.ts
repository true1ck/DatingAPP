import assert from "node:assert/strict";
import { test } from "node:test";
import {
  codeRequestProblem,
  deleteProblem,
  indianMobile,
  requestCode,
  verifyProblem,
} from "./delete-account.ts";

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

test("a code is asked of the function that answers alike, without wanting an account", async () => {
  const sent: { url: string; init: RequestInit }[] = [];
  const answering = (status: number) =>
    (async (url: string, init: RequestInit) => {
      sent.push({ url, init });
      return new Response("{}", { status });
    }) as unknown as typeof fetch;
  const api = { url: "http://api", key: "anon", headers: { "x-mila-client-ip": "203.0.113.9" } };
  assert.equal(await requestCode("+919800000001", api, answering(200)), true);
  assert.equal(sent[0]!.url, "http://api/functions/v1/auth-otp");
  assert.deepEqual(JSON.parse(String(sent[0]!.init.body)), {
    phone: "+919800000001",
    create_user: false,
  });
  assert.equal((sent[0]!.init.headers as Record<string, string>)["x-mila-client-ip"], "203.0.113.9");
  assert.equal(await requestCode("+919800000001", api, answering(503)), false);
  const down = (async () => {
    throw new TypeError("down");
  }) as typeof fetch;
  assert.equal(await requestCode("+919800000001", api, down), false);
});

test("what stops a code never speaks of the number's account", () => {
  assert.equal(codeRequestProblem(200), null);
  assert.match(codeRequestProblem(400)!, /10 digit/);
  assert.match(codeRequestProblem(429)!, /minute/);
  assert.match(codeRequestProblem(503)!, /aren't available/);
});

test("explains a refused code and a refused deletion", () => {
  assert.match(verifyProblem({ status: 403, code: "otp_expired" }), /wrong or has run out/);
  assert.match(verifyProblem({ status: 429 }), /15 minutes/);
  assert.match(deleteProblem("account_closed"), /closed/);
  assert.match(deleteProblem("anything_else"), /Try again/);
  assert.match(deleteProblem("toString"), /Try again/);
});
