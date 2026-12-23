import assert from "node:assert/strict";
import { test } from "node:test";
import { appleAssociation, assetLinks } from "./well-known.ts";

const fingerprint = Array.from({ length: 32 }, () => "ab").join(":");

test("Android's file names the package and its certificates", () => {
  const links = assetLinks({ ANDROID_PACKAGE: "app.mila", ANDROID_CERT_SHA256: `${fingerprint}, ${fingerprint}` });
  assert.equal(links?.[0]?.target.package_name, "app.mila");
  assert.deepEqual(links?.[0]?.target.sha256_cert_fingerprints, [
    fingerprint.toUpperCase(),
    fingerprint.toUpperCase(),
  ]);
});

test("nothing is published when unset or malformed", () => {
  assert.equal(assetLinks({}), null);
  assert.equal(assetLinks({ ANDROID_PACKAGE: "app.mila" }), null);
  assert.equal(assetLinks({ ANDROID_PACKAGE: "app.mila", ANDROID_CERT_SHA256: "abc" }), null);
  assert.equal(appleAssociation({}), null);
  assert.equal(appleAssociation({ APPLE_APP_ID: "app.mila" }), null);
});

test("Apple's file lists the app's paths, never the share page", () => {
  const file = appleAssociation({ APPLE_APP_ID: "ABCDE12345.app.mila" });
  const detail = file?.applinks.details[0];
  assert.deepEqual(detail?.appIDs, ["ABCDE12345.app.mila"]);
  assert.ok(detail?.components.some((c) => c["/"] === "/i/*"));
  assert.ok(!detail?.components.some((c) => c["/"].startsWith("/s/")));
});
