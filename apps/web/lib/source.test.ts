import assert from "node:assert/strict";
import { test } from "node:test";
import { linkSource, withSource } from "./source.ts";

test("keeps a short plain tag from a link, and nothing else", () => {
  assert.equal(linkSource({ src: " Insta-Asha " }), "insta-asha");
  assert.equal(linkSource({ utm_source: "poster.blr" }), "poster.blr");
  for (const src of ["", "organic", "partner:ABC", "<b>", "x".repeat(33), ["a", "b"], undefined]) {
    assert.equal(linkSource({ src }), null, String(src));
  }
});

test("adds it to an address", () => {
  assert.equal(withSource("/download", null), "/download");
  assert.equal(withSource("/download", "insta"), "/download?src=insta");
  assert.equal(withSource("join?code=ABC", "insta"), "join?code=ABC&src=insta");
});
