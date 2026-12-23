import assert from "node:assert/strict";
import { test } from "node:test";
import { errorText, GENERAL_ERROR, rpcCode } from "./errors.ts";

test("shows its own words for known codes and nothing from the address bar", () => {
  const table = { reason_required: "Say why." };
  assert.equal(errorText(table, "reason_required"), "Say why.");
  assert.equal(errorText(table, "not_allowed"), "Your role can't do this.");
  assert.equal(errorText(table, "Send your password to…"), GENERAL_ERROR);
  assert.equal(errorText(table, "toString"), GENERAL_ERROR);
  assert.equal(errorText(table, "__proto__"), GENERAL_ERROR);
  assert.equal(errorText(table, undefined), null);
  assert.equal(errorText(table, ["a", "b"]), null);
});

test("takes the code from a database error", () => {
  assert.equal(rpcCode({ code: "P0001", message: "not_pending" }), "not_pending");
  assert.equal(rpcCode({ code: "42501", message: "permission denied for table x" }), "not_allowed");
  const quiet = console.error;
  console.error = () => {};
  try {
    assert.equal(rpcCode({ code: "XX000", message: "boom" }), "server");
  } finally {
    console.error = quiet;
  }
});
