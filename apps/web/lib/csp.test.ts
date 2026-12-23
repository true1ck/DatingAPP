import assert from "node:assert/strict";
import { test } from "node:test";
import { contentSecurityPolicy } from "./csp.ts";

const production = contentSecurityPolicy({
  nonce: "abc",
  apiOrigin: "https://api.example.com",
  secure: true,
  dev: false,
});

test("scripts and styles need the request's nonce, and nothing is inline or eval", () => {
  assert.match(production, /script-src 'self' 'nonce-abc' 'strict-dynamic';/);
  assert.match(production, /style-src 'self' 'nonce-abc';/);
  assert.doesNotMatch(production, /unsafe-/);
});

test("only this site and the API may be loaded from, and nobody may frame us", () => {
  assert.match(production, /default-src 'self'/);
  assert.match(production, /img-src 'self' data: https:\/\/api\.example\.com;/);
  assert.match(production, /connect-src 'self' https:\/\/api\.example\.com;/);
  assert.match(production, /frame-ancestors 'none'/);
  assert.match(production, /upgrade-insecure-requests/);
});

test("a plain HTTP setup is not upgraded", () => {
  const local = contentSecurityPolicy({
    nonce: "abc",
    apiOrigin: "http://127.0.0.1:54321",
    secure: false,
    dev: false,
  });
  assert.doesNotMatch(local, /upgrade-insecure/);
});
