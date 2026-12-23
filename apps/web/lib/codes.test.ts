import assert from "node:assert/strict";
import { test } from "node:test";
import { normalizeCode } from "./codes.ts";

test("tidies a typed or linked code", () => {
  assert.equal(normalizeCode("abcd-1234"), "ABCD1234");
  assert.equal(normalizeCode(" run 28 "), "RUN28");
});

test("refuses anything that can't be a code", () => {
  for (const bad of ["", "abc", "a".repeat(21), "ABC<script>", "abc%20d", "क ख ग घ"]) {
    assert.equal(normalizeCode(bad), null, bad);
  }
});
