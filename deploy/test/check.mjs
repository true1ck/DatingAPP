// Walks through the public door of a test install as the app would (sign in,
// database, files, live updates, web) and checks that everything else is shut.
// Needs app.mila.test and api.mila.test in /etc/hosts, and:
//   MILA_ENV_FILE=... NODE_EXTRA_CA_CERTS=<data>/state/test-ca.crt node deploy/test/check.mjs
import { execFileSync } from "node:child_process";
import { randomInt, randomUUID } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import https from "node:https";

const env = Object.fromEntries(
  [...readFileSync(process.env.MILA_ENV_FILE, "utf8").matchAll(/^([A-Z0-9_]+)='(.*)'$/gm)]
    .map((m) => [m[1], m[2]]),
);
if (env.MILA_MODE !== "internal") throw new Error("Only against a test install.");
const api = env.SUPABASE_PUBLIC_URL;
const web = env.SITE_URL;
const key = env.SUPABASE_PUBLISHABLE_KEY;
const container = (service) => `${env.MILA_PROJECT}-${service}-1`;

let failures = 0;
function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** A request whose path is sent exactly as written (fetch would tidy it). */
function status(base, method, path, headers = {}) {
  const url = new URL(base);
  return new Promise((resolve, reject) => {
    const request = https.request(
      { host: url.hostname, port: url.port, path, method, headers },
      (response) => {
        response.resume();
        resolve(response.statusCode);
      },
    );
    request.on("error", reject);
    request.end();
  });
}

async function call(path, { token, method = "POST", body, raw, headers = {} } = {}) {
  const response = await fetch(`${api}${path}`, {
    method,
    headers: {
      apikey: key,
      ...(body ? { "content-type": "application/json" } : {}),
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...headers,
    },
    body: raw ?? (body ? JSON.stringify(body) : undefined),
  });
  const bytes = Buffer.from(await response.arrayBuffer());
  let parsed = null;
  try {
    parsed = JSON.parse(bytes.toString("utf8"));
  } catch {
    parsed = null;
  }
  return { status: response.status, body: parsed, bytes, headers: response.headers };
}

// ---- What must not be reachable, even holding the secret key ----------------
const secret = { apikey: env.SUPABASE_SECRET_KEY, authorization: `Bearer ${env.SUPABASE_SECRET_KEY}` };
const closed = [
  "GET /auth/v1/admin/users", "POST /auth/v1/signup", "GET /auth/v1/settings",
  "GET /auth/v1/health", "POST /auth/v1/invite", "GET /rest/v1/", "GET /rest/v1",
  "POST /graphql/v1", "GET /pg/tables", "GET /storage/v1/s3", "GET /storage/v1/bucket",
  "GET /storage/v1/status", "GET /realtime/v1/api/tenants", "GET /",
  // Internal functions (docs/api.md).
  ..."auth-send-sms auth-verify push-send payments-reconcile refunds-send email-send ops-alert member-access embed-answers purge-files export-build hard-delete chat-screen banned-faces travel-times admin-unblock-phone main _shared"
    .split(" ").map((name) => `POST /functions/v1/${name}`),
  // Trying to climb out of an allowed prefix.
  "GET /rest/v1/../auth/v1/admin/users", "GET /auth/v1/factors/../admin/users",
  "GET /storage/v1/object/%2e%2e/%2e%2e/auth/v1/admin/users", "GET /storage/v1/object/..%2fbucket",
  "GET //rest/v1/", "POST /functions/v1/healthz/../purge-files",
  "GET /storage/v1/render/image/../../../auth/v1/admin/users",
  // Members sign in by code and change nothing about the account from outside.
  "POST /auth/v1/token?grant_type=password", "POST /auth/v1/token",
  "POST /auth/v1/token?grant_type=password&grant_type=refresh_token", "PUT /auth/v1/user",
  // Links are signed one way only, and reached through no other address.
  "POST /storage/v1/render/image/sign/photos/x.jpg", "POST /functions/v1/storage-sign",
  "POST /functions/v1/auth-otp",
];
const open = [];
for (const entry of closed) {
  const [method, path] = entry.split(" ");
  const code = await status(api, method, path, secret);
  if (code !== 404) open.push(`${entry} ${code}`);
}
check(`${closed.length} internal and admin paths answer 404`, open.length === 0, open);

const health = await call("/functions/v1/healthz", { method: "GET" });
check("healthz answers without a key check failing", health.body?.ok === true, health);
const anonymousHealth = await fetch(`${api}/functions/v1/healthz`);
check("an uptime monitor needs no API key", anonymousHealth.status === 200, anonymousHealth.status);

// ---- A member, from code to chat subscription --------------------------------
const fakes = `http://127.0.0.1:${process.env.FAKES_PORT ?? 58200}`;
async function sentCode(phone) {
  const sent = await (await fetch(`${fakes}/sent?channel=sms`)).json();
  return sent.findLast((message) => message.to === phone && message.variables.otp)?.variables.otp;
}

const phone = `+9198${String(randomInt(1e8)).padStart(8, "0")}`;
let userId = null;
try {
  const requested = await call("/auth/v1/otp", { body: { phone } });
  check("a code is requested through the SMS hook", requested.status === 200, requested.body);
  let code;
  for (let attempt = 0; attempt < 20 && !code; attempt++) {
    code = await sentCode(phone);
    if (!code) await sleep(500);
  }
  const verified = await call("/auth/v1/verify", { body: { type: "sms", phone, token: code } });
  const token = verified.body?.access_token;
  userId = verified.body?.user?.id ?? null;
  check("the code signs the member in", !!token, verified.body);

  const onboarding = await call("/rest/v1/rpc/get_onboarding", { token, body: {} });
  check("database functions answer", onboarding.body?.next_route === "/consent", onboarding.body);
  const table = await call("/rest/v1/cities?select=code", { token, method: "GET" });
  check("tables answer through row-level security", table.status === 200, table.body);
  const refreshed = await call("/auth/v1/token?grant_type=refresh_token", {
    body: { refresh_token: verified.body?.refresh_token },
  });
  check("the session refreshes", !!refreshed.body?.access_token, refreshed.body);
  const session = refreshed.body?.access_token ?? token;

  const jpeg = Buffer.from(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q==",
    "base64",
  );
  const name = `${userId}/${randomUUID()}.jpg`;
  const uploaded = await call(`/storage/v1/object/photos/${name}`, {
    token: session,
    raw: jpeg,
    headers: { "content-type": "image/jpeg" },
  });
  check("a member uploads a photo", uploaded.status === 200, uploaded.body);
  const read = await call(`/storage/v1/object/authenticated/photos/${name}`, {
    token: session,
    method: "GET",
  });
  check("and reads it back", read.status === 200 && read.bytes.equals(jpeg), read.status);
  const small = await call(`/storage/v1/render/image/authenticated/photos/${name}?width=160`, {
    token: session,
    method: "GET",
  });
  check("asking for a smaller copy gets the original", small.status === 200 && small.bytes.equals(jpeg), {
    status: small.status,
    body: small.body,
  });
  const signed = await call(`/storage/v1/object/sign/photos/${name}`, {
    token: session,
    body: { expiresIn: 60, transform: { width: 160 } },
  });
  const link = await fetch(`${api}/storage/v1${signed.body?.signedURL}`);
  check("a signed link for a smaller copy works", link.status === 200, {
    url: signed.body?.signedURL?.split("?")[0],
    status: link.status,
  });
  const hour = await call(`/storage/v1/object/sign/photos`, {
    token: session,
    body: { expiresIn: 3600, paths: [name] },
  });
  check("links for an hour are signed", !!hour.body?.[0]?.signedURL, hour.body);
  const longer = [];
  for (const expiresIn of [3601, 315360000, "315360000"]) {
    const answer = await call(`/storage/v1/object/sign/photos/${name}`, {
      token: session,
      body: { expiresIn },
    });
    if (answer.status !== 400 || answer.body?.signedURL) longer.push([expiresIn, answer.status]);
  }
  check("no link lasts more than an hour", longer.length === 0, longer);
  const removed = await call(`/storage/v1/object/photos/${name}`, { token: session, method: "DELETE" });
  check("a member deletes their upload", removed.status === 200, removed.body);

  // Live updates: a member joins their own private channel and hears what the
  // database says on it, through the proxy. Nobody joins another's.
  const listen = (member, then) => new Promise((resolve) => {
    const socket = new WebSocket(
      `${api.replace("https:", "wss:")}/realtime/v1/websocket?apikey=${key}&vsn=1.0.0`,
    );
    const timer = setTimeout(() => done("no answer"), 30000);
    function done(result) {
      clearTimeout(timer);
      socket.close();
      resolve(result);
    }
    socket.onopen = () =>
      socket.send(JSON.stringify({
        topic: `realtime:member:${member}`,
        event: "phx_join",
        ref: "1",
        join_ref: "1",
        payload: { access_token: session, config: { private: true } },
      }));
    socket.onerror = () => done("socket error");
    socket.onmessage = (message) => {
      const { event, payload } = JSON.parse(message.data);
      if (event === "phx_reply" && payload.status !== "ok") done("refused");
      else if (event === "phx_reply" && then) setTimeout(then, 1500);
      else if (event === "phx_reply") done("joined");
      else if (event === "broadcast" && payload.event === "dates") done("heard");
    };
  });
  const heard = await listen(userId, () =>
    execFileSync("docker", [
      "exec", container("db"), "psql", "-U", "postgres", "-qc",
      `select public.send_live('${userId}', 'dates', '{}'::jsonb)`,
    ]));
  check("a member hears live updates on their own channel", heard === "heard", heard);
  const other = await listen("00000000-0000-4000-8000-000000000001");
  check("and can't join anyone else's", other === "refused", other);

  const out = await call("/auth/v1/logout", { token: session });
  check("signing out works", out.status === 204, out.body);

  // Asked without wanting an account, a number with one and a number without
  // one are answered alike, the first time and after. Neither is then held
  // back from asking for its code.
  const absent = `+9197${String(randomInt(1e8)).padStart(8, "0")}`;
  const answers = [];
  for (const create_user of [false, false, true]) {
    for (const number of [phone, absent]) {
      const answer = await call("/auth/v1/otp", { body: { phone: number, create_user } });
      answers.push(`${create_user} ${answer.status} ${answer.bytes}`);
    }
  }
  check(
    "a code request says nothing about who has an account",
    answers.every((answer, i) => answer === answers[i - (i % 2)]) && answers[0] === "false 200 {}" &&
      answers[4] === "true 200 {}",
    answers,
  );
} finally {
  if (userId) {
    execFileSync("docker", [
      "exec", container("db"), "psql", "-U", "postgres", "-qc",
      `delete from auth.users where id = '${userId}'`,
    ]);
  }
}

// ---- The web app --------------------------------------------------------------
const login = await fetch(`${web}/login`);
check("the web app answers", login.status === 200, login.status);
check("with HSTS", !!login.headers.get("strict-transport-security"), [...login.headers]);
const redirect = await status(web.replace(/:\d+$/, `:${env.MILA_HTTPS_PORT}`), "GET", "/app");
check("/app leads to the app's folder", redirect === 302, redirect);

if (existsSync(new URL("../../apps/mobile/web/index.html", import.meta.url))) {
  const shell = await fetch(`${web}/app/auth/phone`);
  const html = await shell.text();
  check("the app's web client answers on its own paths",
    shell.status === 200 && html.includes('<base href="/app/">'), shell.status);
  const policy = shell.headers.get("content-security-policy") ?? "";
  check("under a content policy that lets it reach the API and nothing else of ours",
    policy.includes(`connect-src 'self' blob: data: ${api} ${api.replace(/^https/, "wss")} `), policy);
  const script = await fetch(`${web}/app/main.dart.js`);
  const code = await script.text();
  check("its code is built for this server",
    script.status === 200 && code.includes(api) && code.includes(key), script.status);
  check("with no server secret in it",
    ![env.SUPABASE_SECRET_KEY, env.SERVICE_ROLE_KEY, env.JWT_SECRET].some((s) => code.includes(s)));
}

// ---- What a release of the website adds -----------------------------------------
const has = (path) => existsSync(new URL(`../../${path}`, import.meta.url));
if (has("apps/web/app/healthz")) {
  const up = await fetch(`${web}/healthz`);
  check("the website's health check reads the database", up.status === 200, up.status);
}
if (has("packages/copy")) {
  for (const path of ["/privacy", "/terms"]) {
    const page = await (await fetch(`${web}${path}`)).text();
    check(
      `${path} names the business, with no blank left`,
      page.includes(env.LEGAL_ENTITY_NAME) && !/\[(legal entity name|registered address)\]/.test(page),
      page.match(/\[[a-z ]+\]/g),
    );
  }
}
if (has("apps/web/app/.well-known") && env.ANDROID_PACKAGE) {
  const links = await fetch(`${web}/.well-known/assetlinks.json`);
  check("app links are published", links.status === 200 && (await links.text()).includes(env.ANDROID_PACKAGE), links.status);
}

// ---- Guessing codes is slowed down --------------------------------------------
const answers = [];
for (let attempt = 0; attempt < 26; attempt++) {
  answers.push(await call("/rest/v1/rpc/check_code", { body: { code: `NOSUCH${attempt}` } }));
}
const limited = answers.findIndex((answer) => answer.status === 429);
check("code checks are limited after twenty a minute", limited === 20, answers.map((a) => a.status));
check(
  "with an error the app can read",
  answers.at(-1).body?.message === "rate_limited" &&
    answers.at(-1).headers.get("access-control-allow-origin") === "*",
  answers.at(-1).body,
);
const disguised = await call("/rest/v1/rpc/check%5Fcode", { body: { code: "NOSUCH" } });
check("however the path is written", disguised.status === 429, disguised.status);
let views = 0;
for (let attempt = 0; attempt < 36 && views !== 429; attempt++) {
  views = (await fetch(`${web}/i/NOSUCH${attempt}`)).status;
}
check("and so are the pages that look a code up", views === 429, views);

// ---- Nothing secret in the proxy's log -----------------------------------------
const logFile = execFileSync("docker", ["exec", container("caddy"), "cat", "/data/log/access.log"], {
  encoding: "utf8", maxBuffer: 256 * 1024 * 1024,
});
const shared = await fetch(`${web}/s/secretsharetoken123`);
check("a shared date's page is kept nowhere and sends its address nowhere",
  /no-store/.test(shared.headers.get("cache-control") ?? "") &&
    shared.headers.get("referrer-policy") === "no-referrer", [...shared.headers]);
// Written another way, the token is still a token.
await status(web, "GET", "//s/secretsharetoken123");
await status(web, "GET", "/S/secretsharetoken123");
await sleep(500);
const after = execFileSync("docker", ["exec", container("caddy"), "cat", "/data/log/access.log"], {
  encoding: "utf8", maxBuffer: 256 * 1024 * 1024,
});
check("the access log has entries", logFile.includes('"uri"'), logFile.slice(0, 200));
check(
  "without query strings, keys or share codes",
  !/apikey=|token=|authorization|Bearer|secretsharetoken123/i.test(after),
  after.match(/.{0,80}(apikey=|token=|authorization|Bearer|secretsharetoken123).{0,80}/i)?.[0],
);

process.exit(failures ? 1 : 0);
