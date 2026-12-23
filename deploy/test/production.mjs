// What a test install does from the outside without the stand-ins:
//   node production.mjs member           a +9100 test member signs in and reads their photo
//   node production.mjs member refuses   and without vendor keys nothing pretends to work
// MILA_ENV_FILE names the install's settings; NODE_EXTRA_CA_CERTS trusts its CA.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const env = Object.fromEntries(
  [...readFileSync(process.env.MILA_ENV_FILE, "utf8").matchAll(/^([A-Z0-9_]+)='(.*)'$/gm)].map(
    (match) => [match[1], match[2]],
  ),
);

async function call(path, { token, body, method = "POST" } = {}) {
  const response = await fetch(env.SUPABASE_PUBLIC_URL + path, {
    method,
    headers: {
      apikey: env.SUPABASE_PUBLISHABLE_KEY,
      "content-type": "application/json",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: method === "GET" ? undefined : JSON.stringify(body ?? {}),
  });
  const bytes = Buffer.from(await response.arrayBuffer());
  let json = null;
  try {
    json = JSON.parse(bytes.toString());
  } catch {
    // A file, not JSON.
  }
  return { status: response.status, json, bytes };
}

async function signIn() {
  const [number, code] = (env.SMS_TEST_OTP ?? "").split(",")[0].split(":");
  assert.ok(code, "no test number: mila test-login add, or mila seed-test");
  let sent = await call("/auth/v1/otp", { body: { phone: `+${number}` } });
  if (sent.status === 429) {
    // Auth allows one code per number every 30 seconds.
    await new Promise((resolve) => setTimeout(resolve, 31_000));
    sent = await call("/auth/v1/otp", { body: { phone: `+${number}` } });
  }
  assert.equal(sent.status, 200, `code request: ${sent.status}`);
  const verified = await call("/auth/v1/verify", {
    body: { type: "sms", phone: `+${number}`, token: code },
  });
  assert.equal(verified.status, 200, `code check: ${verified.status}`);
  return { token: verified.json.access_token, id: verified.json.user.id };
}

const modes = process.argv.slice(2);
const { token, id } = await signIn();

if (modes.includes("member")) {
  const onboarding = await call("/rest/v1/rpc/get_onboarding", { token });
  assert.equal(onboarding.status, 200);
  const photos = await call(
    `/rest/v1/photos?select=storage_path&user_id=eq.${id}&order=position`,
    { token, method: "GET" },
  );
  assert.ok(photos.json.length > 0, "the test member has no photos");
  const photo = await call(`/storage/v1/object/authenticated/photos/${photos.json[0].storage_path}`, {
    token,
    method: "GET",
  });
  assert.equal(photo.status, 200);
  const digest = createHash("sha256").update(photo.bytes).digest("hex");
  console.log(`${onboarding.json.state} ${photos.json.length} photos ${digest}`);
}

if (modes.includes("refuses")) {
  const sms = await call("/auth/v1/otp", { body: { phone: "+919812345678" } });
  assert.ok(sms.status >= 400, `a code to a real number without an SMS vendor: ${sms.status}`);
  const check = await call("/functions/v1/verification-start", { token });
  assert.ok(check.status >= 400, `an identity check without a vendor: ${check.status}`);
  const webhook = await call("/functions/v1/verification-webhook");
  assert.ok(webhook.status >= 400, `an unsigned verification result: ${webhook.status}`);
  console.log("ok    without vendor keys, sign-in SMS and identity checks fail plainly");
}
