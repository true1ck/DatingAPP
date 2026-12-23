import { assert, assertEquals, assertFalse } from "@std/assert";
import { isCronCall } from "./cron.ts";
import { hmacHex } from "./crypto.ts";

const secret = "unit-test-cron-secret";
const now = 1_800_000_000_000;
const at = now / 1000;

function request(headers: Record<string, string>, body = '{"a": 1}') {
  return new Request("http://local", { method: "POST", headers, body });
}

async function signed(name: string, body: string, when = at, key = secret) {
  return { "x-cron-signature": `${when}.${await hmacHex(key, `${when}.${name}.${body}`)}` };
}

Deno.test("accepts the database's signature and leaves the body readable", async () => {
  const req = request(await signed("push-send", '{"a": 1}'));
  assert(await isCronCall(req, "push-send", secret, now));
  assertEquals(await req.json(), { a: 1 });
});

Deno.test("accepts a signature PostgreSQL made", async () => {
  // encode(extensions.hmac('1800000000.push-send.' || '{"a": 1}'::jsonb::text, ...), 'hex')
  const fromSql = "738d25ab72fe6fa64af19d168ac86ef2b46fae2bf851f7230653ec0bea21dc92";
  const req = request({ "x-cron-signature": `1800000000.${fromSql}` });
  assert(await isCronCall(req, "push-send", secret, now));
});

Deno.test("a signature is for one function, one body, one key and five minutes", async () => {
  const body = '{"a": 1}';
  const good = await signed("push-send", body);
  assertFalse(await isCronCall(request(good), "ops-alert", secret, now), "another function");
  assertFalse(await isCronCall(request(good, '{"a": 2}'), "push-send", secret, now), "body");
  assertFalse(await isCronCall(request(good), "push-send", "another", now), "key");
  assertFalse(await isCronCall(request(good), "push-send", secret, now + 301_000), "late");
  assertFalse(await isCronCall(request(good), "push-send", secret, now - 301_000), "early");
  assert(await isCronCall(request(good), "push-send", secret, now + 299_000));
  for (const header of ["", "x", `${at}.`, `.abc`, `${good["x-cron-signature"]}.more`]) {
    assertFalse(
      await isCronCall(request({ "x-cron-signature": header }), "push-send", secret, now),
    );
  }
});

Deno.test("an operator may send the secret, and no secret means no entry", async () => {
  assert(await isCronCall(request({ "x-cron-secret": secret }), "push-send", secret));
  assertFalse(await isCronCall(request({ "x-cron-secret": "no" }), "push-send", secret));
  assertFalse(await isCronCall(request({}), "push-send", secret));
  assertFalse(await isCronCall(request({ "x-cron-secret": "" }), "push-send", ""));
  assertFalse(await isCronCall(request({ "x-cron-secret": "x" }), "push-send", undefined));
});
