import { assertEquals, assertRejects } from "@std/assert";
import { hmacHex } from "../_shared/crypto.ts";
import { sandboxProvider } from "../_shared/verification.ts";
import { handleWebhook, type WebhookDeps } from "./handler.ts";

const secret = "a-sandbox-secret";
const at = 1_800_000_000;
const provider = sandboxProvider(secret, () => at * 1000);

async function signed(body: unknown, options: { secret?: string; at?: number } = {}) {
  const raw = JSON.stringify(body);
  const time = String(options.at ?? at);
  return new Request("http://local", {
    method: "POST",
    body: raw,
    headers: {
      "x-sandbox-timestamp": time,
      "x-sandbox-signature": await hmacHex(options.secret ?? secret, `${time}.${raw}`),
    },
  });
}

function deps(outcome: Awaited<ReturnType<WebhookDeps["apply"]>>) {
  const calls: string[] = [];
  const d: WebhookDeps = {
    provider,
    apply: (r) => {
      calls.push(`apply ${r.ref} ${r.passed}`);
      return Promise.resolve(outcome);
    },
    eraseUnderage: (user) => {
      calls.push(`erase ${user}`);
      return Promise.resolve();
    },
    storeSelfie: (user, id, jpeg) => {
      calls.push(`selfie ${user}/${id} ${jpeg.length}`);
      return Promise.resolve();
    },
  };
  return { d, calls };
}

const passed = {
  ref: "sandbox_1",
  status: "passed",
  liveness_passed: true,
  dob: "1996-02-03",
  selfie_base64: btoa("jpg"),
};

Deno.test("an unsigned, forged or old result is refused before anything happens", async () => {
  const { d, calls } = deps({ outcome: "passed" });
  const unsigned = new Request("http://local", { method: "POST", body: JSON.stringify(passed) });
  await assertRejects(() => handleWebhook(unsigned, d), Error, "Bad signature");
  const forged = await signed(passed, { secret: "guess" });
  await assertRejects(() => handleWebhook(forged, d), Error, "Bad signature");
  const stale = await signed(passed, { at: at - 3600 });
  await assertRejects(() => handleWebhook(stale, d), Error, "Bad signature");
  assertEquals(calls, []);
});

Deno.test("a pass stores the selfie", async () => {
  const { d, calls } = deps({ outcome: "passed", user_id: "u", verification_id: "v" });
  assertEquals((await handleWebhook(await signed(passed), d)).status, 200);
  assertEquals(calls, ["apply sandbox_1 true", "selfie u/v 3"]);
});

Deno.test("an under-age result erases the account and keeps no selfie", async () => {
  const { d, calls } = deps({ outcome: "underage", user_id: "u" });
  await handleWebhook(await signed(passed), d);
  assertEquals(calls, ["apply sandbox_1 true", "erase u"]);
});

Deno.test("a failure stores nothing", async () => {
  const { d, calls } = deps({ outcome: "failed", user_id: "u", verification_id: "v" });
  await handleWebhook(await signed({ ...passed, status: "failed" }), d);
  assertEquals(calls, ["apply sandbox_1 false"]);
});

Deno.test("a pass that looks like a banned member is not applied", async () => {
  const { d, calls } = deps({ outcome: "passed" });
  d.screen = (result) => {
    calls.push(`screen ${result.ref}`);
    return Promise.resolve(true);
  };
  const response = await handleWebhook(await signed(passed), d);
  assertEquals(await response.json(), { ok: true });
  assertEquals(calls, ["screen sandbox_1"]);

  d.screen = () => Promise.resolve(false);
  calls.length = 0;
  await (await handleWebhook(await signed(passed), d)).body?.cancel();
  assertEquals(calls[0], "apply sandbox_1 true");
});
