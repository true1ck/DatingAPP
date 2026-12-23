import assert from "node:assert/strict";
import { test } from "node:test";
import { checkinWords, isShareToken } from "./share.ts";

test("only something shaped like a share token is looked up", () => {
  assert.equal(isShareToken("yJEy_hV8nvDzQOP4_aAlt9Uj"), true);
  for (const bad of ["", "short", "a".repeat(65), "has space in it 1234567", "../../etc/passwd_______"]) {
    assert.equal(isShareToken(bad), false, bad);
  }
});

test("every check-in state has words, and the worrying ones say so", () => {
  const states = ["not_due", "waiting", "all_good", "left", "following_up"];
  const heads = states.map((s) => checkinWords(s, "Asha").headline);
  assert.equal(new Set(heads).size, states.length);
  assert.deepEqual(
    states.filter((s) => checkinWords(s, "Asha").worry),
    ["waiting", "following_up"],
  );
  for (const state of states) assert.match(checkinWords(state, "Asha").text, /Asha/);
  // A state added later is treated with care rather than as fine.
  assert.equal(checkinWords("something_new", "Asha").worry, true);
});
