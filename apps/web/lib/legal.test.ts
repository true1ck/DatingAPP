import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import {
  assertNoBlanks,
  blanksIn,
  fillBlanks,
  LEGAL_BLANKS,
  PUBLISHED_DOCUMENTS,
  unfilled,
} from "./legal.ts";

const read = (file: string) =>
  readFileSync(new URL(`../../../packages/copy/${file}`, import.meta.url), "utf8");
const everything = Object.fromEntries(Object.values(LEGAL_BLANKS).map((name) => [name, "filled"]));

test("finds blanks and leaves links alone", () => {
  assert.deepEqual(blanksIn("We are [legal entity name]. [Contact](/contact) us at [support email]."), [
    "legal entity name",
    "support email",
  ]);
});

test("fills known blanks with plain text only", () => {
  const out = fillBlanks("<!-- note -->\nWe are [legal entity name], [unknown thing].", {
    LEGAL_ENTITY_NAME: "Acme <b>[x]</b> Pvt Ltd",
  });
  assert.equal(out, "We are Acme bx/b Pvt Ltd, [unknown thing].");
});

test("every blank in the published texts has a setting", () => {
  for (const file of PUBLISHED_DOCUMENTS) {
    for (const blank of blanksIn(fillBlanks(read(file), {}))) {
      assert.ok(Object.hasOwn(LEGAL_BLANKS, blank), `${file}: [${blank}] has no setting`);
    }
  }
});

test("the drafts have blanks, and filling every setting removes them all", () => {
  assert.ok(unfilled({}, read).length > 0);
  assert.deepEqual(unfilled(everything, read), []);
});

test("a build with blanks is refused unless it says it won't be published", () => {
  assert.throws(() => assertNoBlanks({}, read), /privacy-policy\.md: \[legal entity name\] \(set LEGAL_ENTITY_NAME\)/);
  assert.throws(() => assertNoBlanks({ LEGAL_BLANKS: "yes" }, read), /blanks/);
  assert.doesNotThrow(() => assertNoBlanks({ LEGAL_BLANKS: "allow" }, read));
  assert.doesNotThrow(() => assertNoBlanks(everything, read));
});

test("the community rules page lists the same rules as the terms", () => {
  const rules = (file: string, heading: string) =>
    read(file).split(`## ${heading}\n`)[1]!.split("\n## ")[0]!.trim();
  assert.equal(rules("community-rules.md", "The rules"), rules("terms.md", "Community rules"));
});

test("the privacy text names what is kept about a number after an account is erased", () => {
  const text = read("privacy-policy.md").replace(/\s+/g, " ");
  assert.match(text, /erased while it is suspended, we keep a scrambled form of the number and the reason for 12 months/);
  assert.match(text, /your block holds/);
  assert.match(text, /If we ban an account, we keep a scrambled form of the number/);
});
