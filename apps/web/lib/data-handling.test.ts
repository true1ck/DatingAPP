import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { withDataHandling, withNames, withNoticeDate, type DataHandling } from "./data-handling.ts";
import { fillBlanks } from "./legal.ts";

const read = (file: string) =>
  readFileSync(new URL(`../../../packages/copy/${file}`, import.meta.url), "utf8");

const data: DataHandling = {
  hosting: "our own server in Bengaluru, India",
  identity: "our own staff",
  photo: "our own staff",
  others: ["SMS codes and messages: MSG91.", "Internet connection: Cloudflare."],
  delete_days: 14,
  inactive_months: 6,
};

const built = {
  LEGAL_HOSTING: "a host named when the site was built",
  LEGAL_IDENTITY_PROVIDER: "built identity",
  LEGAL_PHOTO_PROVIDER: "built photos",
};

const published = (file: string, handling: DataHandling | null) =>
  withDataHandling(fillBlanks(read(file), withNames(built, handling)), handling);

test("the policy and the notice name what the server says, not fixed companies", () => {
  for (const file of ["privacy-policy.md", "consent-notice-v3.md"]) {
    const text = published(file, data).replace(/\s+/g, " ");
    assert.match(text, /- Hosting: our own server in Bengaluru, India/, file);
    assert.match(text, /- SMS codes and messages: MSG91\. - Internet connection: Cloudflare\./, file);
    assert.match(text, /erased after 14 days/, file);
    assert.match(text, /6 months/, file);
    assert.doesNotMatch(text, /Mumbai|Supabase|OpenAI|Anthropic|Sentry|built|\{\{who|\{\{erased|\{\{unused/, file);
  }
});

test("the written texts name no company that settings decide", () => {
  for (const file of ["privacy-policy.md", "consent-notice-v3.md"]) {
    assert.doesNotMatch(read(file), /Mumbai|Supabase|MSG91|OpenAI|Anthropic|Sentry|Cloudflare/, file);
    assert.doesNotMatch(read(file), /erased after\s+30|unused for\s+12|After\s+12\s+months/, file);
  }
});

test("what the server leaves empty falls back to what the site was built with", () => {
  const text = published("privacy-policy.md", { ...data, hosting: "", photo: "" });
  assert.match(text, /- Hosting: a host named when the site was built/);
  assert.match(text, /- Photo checks: built photos/);
  assert.match(text, /- Identity checks: our own staff/);
});

test("with the settings unread, no time and no company is claimed", () => {
  const text = published("consent-notice-v3.md", null).replace(/\s+/g, " ");
  assert.match(text, /erased after a waiting period/);
  assert.match(text, /After a long time without use/);
  assert.match(text, /Reload this page/);
});

test("the policy says which notice is in force and since when, never a typed date", () => {
  const written = read("privacy-policy.md");
  assert.doesNotMatch(written, /Version \d|version \d|draft of/);
  const text = withNoticeDate(written, { version: "v7", changedOn: "2027-01-05" });
  assert.match(text, /Notice version 7, last changed 5 January 2027\./);
  assert.match(text, /\(version 7\)/);
  assert.match(withNoticeDate(written, null), /Notice version in force, last changed recently\./);
});

test("the policy and the notice name the name kept from the ID and the café told", () => {
  for (const file of ["privacy-policy.md", "consent-notice-v3.md"]) {
    const text = read(file).replace(/\s+/g, " ");
    assert.match(text, /the name on (the|your) ID/, file);
    assert.match(text, /caf\u00e9[^.]*is told both first names and the time|is told both first names and the time/, file);
  }
});
