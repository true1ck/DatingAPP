import assert from "node:assert/strict";
import { test } from "node:test";
import { visitorHeaders } from "./client-ip.ts";

const sent = (headers: Record<string, string>, onHost = true) =>
  visitorHeaders(new Headers(headers), onHost);

test("the address the proxy set is passed on", () => {
  assert.deepEqual(sent({ "X-Mila-Client-IP": "203.0.113.7" }), {
    "x-mila-client-ip": "203.0.113.7",
  });
  assert.deepEqual(sent({ "x-mila-client-ip": "2001:db8::7" }), {
    "x-mila-client-ip": "2001:db8::7",
  });
});

test("with no proxy in front, what a browser wrote is left behind", () => {
  assert.deepEqual(sent({ "x-mila-client-ip": "203.0.113.7" }, false), {});
});

test("only one plain address counts, and only from the proxy's header", () => {
  assert.deepEqual(sent({}), {});
  assert.deepEqual(sent({ "x-mila-client-ip": "somebody" }), {});
  assert.deepEqual(sent({ "x-mila-client-ip": "203.0.113.7, 198.51.100.1" }), {});
  assert.deepEqual(sent({ "x-forwarded-for": "203.0.113.7", "x-real-ip": "203.0.113.7" }), {});
});
