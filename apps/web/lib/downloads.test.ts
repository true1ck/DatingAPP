import assert from "node:assert/strict";
import { test } from "node:test";
import { downloads, safeLink } from "./downloads.ts";

test("shows nothing that isn't set", () => {
  assert.deepEqual(downloads(undefined, {}), { play: null, apk: null, appStore: null, web: null });
  assert.deepEqual(downloads({ ios: "", android: null }, {}).appStore, null);
});

test("only web addresses become links", () => {
  assert.equal(safeLink("javascript:alert(1)"), null);
  assert.equal(safeLink("//example.org/x"), null);
  assert.equal(safeLink("/app/"), "/app/");
  assert.equal(safeLink("https://example.com/mila.apk"), "https://example.com/mila.apk");
});

test("offers the file with what is known about it, until there is a store listing", () => {
  const env = {
    ANDROID_APK_URL: "https://example.com/mila.apk",
    ANDROID_APK_VERSION: "1.0.0",
    ANDROID_APK_SIZE: "25000000",
    ANDROID_APK_SHA256: "A".repeat(64),
  };
  assert.deepEqual(downloads(undefined, env).apk, {
    url: env.ANDROID_APK_URL,
    version: "1.0.0",
    size: 25000000,
    sha256: "a".repeat(64),
  });
  assert.equal(downloads({ ios: null, android: "https://play.google.com/x" }, env).apk, null);
  assert.equal(downloads(undefined, { ...env, ANDROID_APK_SHA256: "nope" }).apk?.sha256, null);
});
