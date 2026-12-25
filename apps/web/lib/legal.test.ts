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

// What the app stores ask of a dating app (apps/mobile/store/README.md).
test("the child safety standards say what Google Play asks for", () => {
  const text = read("child-safety.md").replace(/\s+/g, " ");
  assert.match(text, /cover Mila, the dating app run by \[legal entity name\]/);
  assert.match(text, /do not tolerate child sexual abuse and exploitation/);
  assert.match(text, /report child sexual abuse material, .* to the police or the National Cyber Crime Reporting Portal/);
  assert.match(text, /point of contact for child safety is \[grievance officer name\], \[grievance officer email\]/);
});

test("the way to report that they describe is the one the app shows", () => {
  const app = JSON.parse(
    readFileSync(new URL("../../mobile/lib/l10n/parts/report_en.arb", import.meta.url), "utf8"),
  ) as Record<string, string>;
  const menu = JSON.parse(
    readFileSync(new URL("../../mobile/lib/l10n/parts/intros_en.arb", import.meta.url), "utf8"),
  ) as Record<string, string>;
  const text = read("child-safety.md").replace(/\s+/g, " ");
  const age = read("child-safety.md").match(/Nobody under (\d+) may join/)![1]!;
  for (const label of [menu.introsMore!, app.reportUnderage!.replace("{age}", age), app.reportSafety!]) {
    assert.ok(text.includes(`"${label}"`), `child-safety.md does not name "${label}"`);
  }
});

test("the pages a store asks for are public and listed", () => {
  const source = (file: string) => readFileSync(new URL(`../${file}`, import.meta.url), "utf8");
  for (const page of ["child-safety", "delete-account", "privacy", "contact"]) {
    assert.ok(source("app/sitemap.ts").includes(`"/${page}"`), `${page} is not in the sitemap`);
    assert.ok(source("components/public-shell.tsx").includes(`["/${page}"`), `${page} is not in the footer`);
    assert.ok(source(`app/(public)/${page}/page.tsx`).length > 0);
  }
});
