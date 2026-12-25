import assert from "node:assert/strict";
import { test } from "node:test";
import { affects, compare, denoPackages, pubPackages } from "./audit.mjs";

test("hosted Dart packages are read with their versions", () => {
  const lock = `packages:
  http:
    dependency: "direct main"
    description:
      name: http
      url: "https://pub.dev"
    source: hosted
    version: "1.5.0"
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
sdks:
  dart: ">=3"
`;
  assert.deepEqual(pubPackages(lock), [["http", "1.5.0"]]);
});

test("function packages are read from deno.lock, scoped names included", () => {
  const lock = JSON.stringify({ npm: { "@a/b@1.2.3": {}, "c@2.0.0_d@1": {}, "c@3.0.0": {} } });
  assert.deepEqual(denoPackages(lock), { "@a/b": ["1.2.3"], c: ["2.0.0", "3.0.0"] });
});

test("an advisory covers the versions it lists, or its ranges", () => {
  const listed = { affected: [{ package: { name: "http" }, versions: ["0.13.2"] }] };
  assert.equal(affects(listed, "http", "0.13.2"), true);
  assert.equal(affects(listed, "http", "0.13.3"), false);
  assert.equal(affects(listed, "other", "0.13.2"), false);
  const ranged = {
    affected: [{ package: { name: "x" }, ranges: [{ events: [{ introduced: "0" }, { fixed: "2.0.0" }] }] }],
  };
  assert.equal(affects(ranged, "x", "1.9.9"), true);
  assert.equal(affects(ranged, "x", "2.0.0"), false);
  assert.equal(affects({ ...ranged, withdrawn: "2030-01-01" }, "x", "1.0.0"), false);
  assert.ok(compare("1.0.0-beta.1", "1.0.0") < 0);
  assert.ok(compare("1.10.0", "1.9.0") > 0);
});
