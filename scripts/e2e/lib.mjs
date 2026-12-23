// Shared by the end-to-end checks. They only ever run against the local stack:
// they create and delete users and read one-time codes from the SMS stand-in.
import { execFileSync, spawn } from "node:child_process";
import { randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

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

const FAKES = `http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}`;

/** What the stand-ins received: "sms", "email" or "webhook". */
export async function received(channel) {
  return (await fetch(`${FAKES}/sent?channel=${channel}`)).json();
}

/** Starts the vendor stand-ins (tools/fakes) unless they are already running. */
export async function startFakes() {
  const up = () => received("sms").then(Array.isArray, () => false);
  if (await up()) return;
  const server = fileURLToPath(new URL("../../tools/fakes/server.mjs", import.meta.url));
  const child = spawn(process.execPath, [server], { stdio: "ignore" });
  process.on("exit", () => child.kill());
  child.unref();
  for (let attempt = 0; attempt < 50; attempt++) {
    if (await up()) return;
    await sleep(100);
  }
  throw new Error("The stand-ins in tools/fakes did not start.");
}

/** The newest sign-in code the SMS hook sent to this number. */
export async function smsCode(phone) {
  for (let attempt = 0; attempt < 20; attempt++) {
    const sent = await received("sms");
    const code = sent.findLast((m) => m.to === phone && m.variables.otp)?.variables.otp;
    if (code) return code;
    await sleep(500);
  }
  throw new Error(`No code was sent to ${phone}. Is STAND_IN_SMS=yes in functions/.env?`);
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
  await startFakes();
  const digits = `9198${String(randomInt(1e8)).padStart(8, "0")}`;
  const phone = `+${digits}`;
  const requested = await call("/auth/v1/otp", { body: { phone } });
  if (requested.status !== 200) throw new Error(`no code: ${JSON.stringify(requested.body)}`);
  const verified = await call("/auth/v1/verify", {
    body: { type: "sms", phone, token: await smsCode(phone) },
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
