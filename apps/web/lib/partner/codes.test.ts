import assert from "node:assert/strict";
import { test } from "node:test";
import { codeError, codeFromForm, codeState } from "./codes.ts";

const form = (values: Record<string, string>) => {
  const data = new FormData();
  for (const [name, value] of Object.entries(values)) data.set(name, value);
  return data;
};

test("takes a word, a limit and a name", () => {
  const read = codeFromForm(form({ code: "flyer-1", max_uses: "50", label: " Counter " }));
  assert.equal(read.code, "FLYER1");
  assert.equal(read.max_uses, 50);
  assert.equal(read.label, "Counter");
  assert.deepEqual(read.problems, []);
});

test("takes an empty form as \"make one up\"", () => {
  assert.deepEqual(codeFromForm(form({})), {
    code: null,
    event_id: null,
    max_uses: null,
    label: null,
    wrong: [],
    problems: [],
  });
  assert.equal(codeFromForm(form({ code: "run club-1", max_uses: "20" })).code, "RUNCLUB1");
  assert.deepEqual(codeFromForm(form({ code: "ab!", max_uses: "0" })).wrong, ["code", "max_uses"]);
});

test("says only what is wrong", () => {
  const word = codeFromForm(form({ code: "कापी" }));
  assert.deepEqual([word.wrong, word.problems.length], [["code"], 1]);
  assert.match(word.problems[0]!, /4 to 20 letters/);
  const limit = codeFromForm(form({ code: "RUNCLUB", max_uses: "0" }));
  assert.deepEqual(limit.wrong, ["max_uses"]);
  assert.doesNotMatch(limit.problems.join(), /letters/);
  assert.equal(codeError("too_many_codes")?.includes("100 codes"), true);
});

test("tells a code switched off from one stopped for good", () => {
  const code = { is_active: false, uses: 0, max_uses: null };
  assert.equal(codeState({ ...code, can_switch_on: true }), "Switched off");
  assert.equal(codeState(code), "Stopped");
  assert.equal(codeState({ is_active: true, uses: 2, max_uses: 2 }), "Used up");
});
