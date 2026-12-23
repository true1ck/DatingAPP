// Tries, through the public door of a test install, to get a session round the
// lock on wrong sign-in codes, and to pass off a made-up client address.
// Needs what check.mjs needs:
//   MILA_ENV_FILE=... NODE_EXTRA_CA_CERTS=<data>/state/test-ca.crt node deploy/test/lock.mjs
import { execFileSync } from "node:child_process";
import { createHash, randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import http from "node:http";
import https from "node:https";

const env = Object.fromEntries(
  [...readFileSync(process.env.MILA_ENV_FILE, "utf8").matchAll(/^([A-Z0-9_]+)='(.*)'$/gm)]
    .map((m) => [m[1], m[2]]),
);
if (env.MILA_MODE !== "internal") throw new Error("Only against a test install.");
const api = env.SUPABASE_PUBLIC_URL;
const key = env.SUPABASE_PUBLISHABLE_KEY;
// The gateway behind the proxy (compose.ci.yml): what the proxy protects.
const behind = "http://127.0.0.1:55421";
const fakes = `http://127.0.0.1:${process.env.FAKES_PORT ?? 58200}`;
const secret = { apikey: env.SUPABASE_SECRET_KEY, authorization: `Bearer ${env.SUPABASE_SECRET_KEY}` };

let failures = 0;
function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const db = (sql) =>
  execFileSync("docker", [
    "exec", `${env.MILA_PROJECT}-db-1`, "psql", "-U", "postgres", "-h", "127.0.0.1",
    "-v", "ON_ERROR_STOP=1", "-At", "-c", sql,
  ]).toString().trim();

/** One request, its path sent exactly as written and redirects left alone. */
function send(base, method, path, { headers = {}, json } = {}) {
  const url = new URL(base);
  const body = json ? JSON.stringify(json) : undefined;
  return new Promise((resolve, reject) => {
    const request = (url.protocol === "https:" ? https : http).request(
      {
        host: url.hostname,
        port: url.port,
        path,
        method,
        headers: { ...(body ? { "content-type": "application/json" } : {}), ...headers },
      },
      (response) => {
        let text = "";
        response.on("data", (chunk) => (text += chunk));
        response.on("end", () =>
          resolve({ status: response.statusCode, location: response.headers.location ?? "", text }));
      },
    );
    request.on("error", reject);
    request.end(body);
  });
}
const session = (answer) => /access_token/.test(answer.location + answer.text);
const short = (answer) => ({ status: answer.status, location: answer.location.slice(0, 80), text: answer.text.slice(0, 160) });

const forget = () =>
  db("delete from public.sms_sends; delete from public.rate_limits where bucket = 'auth_verify'");
const numbers = [];
const email = `lock-${randomInt(1e9)}@mila.test`;

/** A number with a code on its way, and the hash of the two that Auth also accepts. */
async function waiting() {
  const digits = `9198${String(randomInt(1e8)).padStart(8, "0")}`;
  numbers.push(digits);
  await send(api, "POST", "/auth/v1/otp", { headers: { apikey: key }, json: { phone: `+${digits}` } });
  for (let attempt = 0; attempt < 20; attempt++) {
    const sent = await (await fetch(`${fakes}/sent?channel=sms`)).json();
    const code = sent.findLast((m) => m.to === `+${digits}` && m.variables.otp)?.variables.otp;
    if (code) return { digits, code, hash: createHash("sha224").update(digits + code).digest("hex") };
    await sleep(500);
  }
  throw new Error("no code was sent");
}
const sessions = (digits) =>
  db(`select count(*) from auth.sessions s join auth.users u on u.id = s.user_id where u.phone = '${digits}'`);
const verify = (json) => send(api, "POST", "/auth/v1/verify", { headers: { apikey: key }, json });

try {
  forget();
  // Without this the rest proves nothing: behind the proxy, the hash alone is enough.
  const control = await waiting();
  const direct = await send(behind, "GET", `/auth/v1/verify?token=${control.hash}&type=signup`, {
    headers: { apikey: key },
  });
  check("(control) behind the proxy, a hashed code signs in without naming the number",
    session(direct) && sessions(control.digits) === "1", short(direct));

  const victim = await waiting();
  const link = (path, type) => `${path}?token=${victim.hash}&type=${type}`;
  for (const type of ["signup", "sms", "magiclink", "email", "invite", "recovery"]) {
    const got = await send(api, "GET", link("/auth/v1/verify", type));
    check(`no session from that hash as a link (${type})`, got.status >= 400 && !session(got), short(got));
  }
  forget();
  for (const path of ["/auth/v1/verify/", "/AUTH/V1/VERIFY", "/auth/v1/%76erify", "//auth/v1/verify",
    "/auth/v1/user/../verify", "/auth/v1/factors/..%2Fverify"]) {
    const got = await send(api, "GET", link(path, "signup"), { headers: { apikey: key } });
    check(`nor with the path written ${path}`, got.status >= 400 && !session(got), short(got));
  }
  const head = await send(api, "HEAD", link("/auth/v1/verify", "signup"), { headers: { apikey: key } });
  check("nor with HEAD", head.status >= 400 && !head.location.includes("access_token"), short(head));
  const posted = await verify({ type: "signup", token_hash: victim.hash });
  check("nor posted as a hash", posted.status === 403 && !session(posted), short(posted));

  forget();
  const wrong = victim.code === "000000" ? "111111" : "000000";
  const tries = [];
  for (let attempt = 0; attempt < 5; attempt++) {
    tries.push((await verify({ type: "sms", phone: `+${victim.digits}`, token: wrong })).status);
  }
  check("five wrong codes are refused", tries.every((status) => status === 403), tries);
  const locked = await verify({ type: "sms", phone: `+${victim.digits}`, token: victim.code });
  check("then even the right code is refused", locked.status === 429 && !session(locked), short(locked));
  const round = await send(api, "GET", link("/auth/v1/verify", "signup"));
  check("and a link with its hash doesn't get round the lock", round.status >= 400 && !session(round),
    short(round));
  check("the locked number has no session", sessions(victim.digits) === "0", sessions(victim.digits));

  // Staff and partners sign in from a link in an email, which is this same GET.
  forget();
  db(`insert into public.invited_emails (email) values ('${email}')`);
  await send(behind, "POST", "/auth/v1/admin/users", { headers: secret, json: { email, email_confirm: true } });
  const made = await send(behind, "POST", "/auth/v1/admin/generate_link", {
    headers: secret,
    json: { type: "magiclink", email },
  });
  const mailed = new URL(JSON.parse(made.text).action_link);
  const opened = await send(api, "GET", `${mailed.pathname}${mailed.search}`);
  check("a sign-in link from an email still works", opened.status === 303 && session(opened), short(opened));

  // --- The address the database counts by --------------------------------------
  db(`create or replace function public.mila_test_seen_ip() returns text language sql stable
        as $$ select current_setting('request.headers', true)::json ->> 'x-mila-client-ip' $$;
      grant execute on function public.mila_test_seen_ip() to anon;
      notify pgrst, 'reload schema'`);
  const forged = "203.0.113.99";
  const seen = (base, headers) =>
    send(base, "POST", "/rest/v1/rpc/mila_test_seen_ip", { headers: { apikey: key, ...headers }, json: {} });
  let through;
  for (let attempt = 0; attempt < 30; attempt++) {
    through = await seen(api, { "X-Mila-Client-IP": forged });
    if (through.status === 200) break;
    await sleep(500);
  }
  const around = await seen(behind, { "X-Mila-Client-IP": forged });
  check("(control) behind the proxy the database believes the header", around.text === `"${forged}"`,
    short(around));
  check("through the proxy a made-up client address never reaches the database",
    through.status === 200 && /^"[0-9a-f.:]+"$/.test(through.text) && !through.text.includes(forged),
    short(through));
} finally {
  const phones = numbers.map((n) => `'${n}'`).join(",") || "''";
  db(`drop function if exists public.mila_test_seen_ip();
      delete from auth.users where phone in (${phones}) or email = '${email}';
      delete from public.invited_emails where email = '${email}';
      notify pgrst, 'reload schema'`);
  forget();
}

if (failures > 0) {
  console.log(`${failures} check(s) failed`);
  process.exit(1);
}
