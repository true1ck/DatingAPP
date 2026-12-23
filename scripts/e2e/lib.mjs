// Shared by the end-to-end checks. They only ever run against the local stack:
// they create and delete users and read one-time codes from container logs.
import { execFileSync, spawnSync } from "node:child_process";
import { randomInt } from "node:crypto";
import { readFileSync } from "node:fs";

export function stackEnv() {
  const out = execFileSync("npx", ["supabase", "status", "-o", "env"], { encoding: "utf8" });
  const env = Object.fromEntries(
    [...out.matchAll(/^([A-Z0-9_]+)="?(.*?)"?$/gm)].map((m) => [m[1], m[2]]),
  );
  if (!/^http:\/\/(127\.0\.0\.1|localhost):/.test(env.API_URL ?? "")) {
    throw new Error("These checks only run against a local Supabase stack.");
  }
  return env;
}

export function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", "supabase_db_mila", "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1"],
    { input: sql, encoding: "utf8" },
  ).trim();
}

/** The newest code the SMS hook logged for this number (SMS_DRY_RUN=true). */
export async function dryRunCode(phone) {
  const pattern = new RegExp(`\\[dry run\\] code for \\${phone}: (\\d{6})`, "g");
  for (let attempt = 0; attempt < 20; attempt++) {
    const logs = spawnSync("docker", ["logs", "--since", "2m", "supabase_edge_runtime_mila"], {
      encoding: "utf8",
    });
    const found = [...`${logs.stdout}${logs.stderr}`.matchAll(pattern)].at(-1);
    if (found) return found[1];
    await sleep(500);
  }
  throw new Error(`No dry-run code logged for ${phone}. Is SMS_DRY_RUN=true?`);
}

/** A request to the local stack. `key` picks the publishable or secret API key. */
export function client(env) {
  return async (path, { token, method = "POST", body = {}, headers = {}, raw } = {}) => {
    const response = await fetch(`${env.API_URL}${path}`, {
      method,
      headers: {
        apikey: env.PUBLISHABLE_KEY,
        ...(raw ? {} : { "content-type": "application/json" }),
        ...(token ? { authorization: `Bearer ${token}` } : {}),
        ...headers,
      },
      body: method === "GET" ? undefined : (raw ?? JSON.stringify(body)),
    });
    const text = await response.text();
    let parsed = null;
    try {
      parsed = text ? JSON.parse(text) : null;
    } catch {
      parsed = text;
    }
    return { status: response.status, body: parsed };
  };
}

/** A new member signed in by phone, with the code read from the function log. */
export async function signInByPhone(call) {
  const digits = `9198${String(randomInt(1e8)).padStart(8, "0")}`;
  const phone = `+${digits}`;
  const requested = await call("/auth/v1/otp", { body: { phone } });
  if (requested.status !== 200) throw new Error(`no code: ${JSON.stringify(requested.body)}`);
  const verified = await call("/auth/v1/verify", {
    body: { type: "sms", phone, token: await dryRunCode(phone) },
  });
  if (!verified.body?.access_token) throw new Error(JSON.stringify(verified.body));
  return { phone, digits, token: verified.body.access_token, id: verified.body.user.id };
}

/** Values from supabase/functions/.env, which local functions run with. */
export function functionEnv() {
  const file = readFileSync(new URL("../../supabase/functions/.env", import.meta.url), "utf8");
  return Object.fromEntries([...file.matchAll(/^([A-Z0-9_]+)=(.*)$/gm)].map((m) => [m[1], m[2]]));
}

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let failures = 0;
export function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}

export function finish() {
  if (failures) console.error(`${failures} check(s) failed`);
  process.exit(failures ? 1 : 0);
}
