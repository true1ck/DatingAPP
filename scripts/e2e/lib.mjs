// Shared by the end-to-end checks. They only ever run against the local stack:
// they create and delete users and read one-time codes from the SMS stand-in.
import { execFileSync, spawn } from "node:child_process";
import { createHmac, randomInt, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const projectId = readFileSync(new URL("../../supabase/config.toml", import.meta.url), "utf8")
  .match(/^project_id\s*=\s*"([A-Za-z0-9_-]+)"/m)?.[1];
if (!projectId) throw new Error("supabase/config.toml has no project_id.");

/** A container of the local stack: "db", "kong", "edge_runtime"... */
export const container = (service) => `supabase_${service}_${projectId}`;

/** The gateway as containers reach it, for the database's own calls. */
export const INTERNAL_API = `http://${container("kong")}:8000`;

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
    ["exec", "-i", container("db"), "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1"],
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
  // Every run comes from one address: don't let earlier runs use up its hour.
  psql("delete from public.sms_sends");
  const digits = `9198${String(randomInt(1e8)).padStart(8, "0")}`;
  const phone = `+${digits}`;
  const requested = await call("/auth/v1/otp", { body: { phone } });
  if (requested.status !== 200) throw new Error(`no code: ${JSON.stringify(requested.body)}`);
  const verified = await call("/auth/v1/verify", {
    body: { type: "sms", phone, token: await smsCode(phone) },
  });
  if (!verified.body?.access_token) throw new Error(JSON.stringify(verified.body));
  return {
    phone,
    digits,
    token: verified.body.access_token,
    refreshToken: verified.body.refresh_token,
    id: verified.body.user.id,
  };
}

/** Values from supabase/functions/.env, which local functions run with. */
export function functionEnv() {
  const file = readFileSync(new URL("../../supabase/functions/.env", import.meta.url), "utf8");
  return Object.fromEntries([...file.matchAll(/^([A-Z0-9_]+)=(.*)$/gm)].map((m) => [m[1], m[2]]));
}

/** A 16x20 JPEG whose EXIF block carries a camera name and GPS position. */
export const photo = Buffer.from(
  "/9j/4AAQSkZJRgABAQAAAQABAAD/4QBuRXhpZgAATU0AKgAAAAgAAgEPAAIAAAAKAAAAJoglAAQAAAABAAAAMAAAAABFMkVDQU1FUkEAAAIAAQACAAAAAk4AAAAAAgAFAAAAAwAAAE4AAAAAAAAADAAAAAEAAAA6AAAAAQAAABEAAAAB/9sAQwANCQoLCggNCwoLDg4NDxMgFRMSEhMnHB4XIC4pMTAuKS0sMzpKPjM2RjcsLUBXQUZMTlJTUjI+WmFaUGBKUVJP/9sAQwEODg4TERMmFRUmTzUtNU9PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09P/8AAEQgAFAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/aAAwDAQACEQMRAD8Ay6KKK5DqCiiigD//2Q==",
  "base64",
);

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** The version of the notice the server asks for now. */
export const noticeVersion = () =>
  psql("select value #>> '{}' from public.app_config where key = 'consent_notice_version'");

/** The first truthy value `read` returns within `seconds`, or null. */
export async function until(read, seconds, every = 500) {
  const stop = Date.now() + seconds * 1000;
  while (Date.now() < stop) {
    const value = await read();
    if (value) return value;
    await sleep(every);
  }
  return null;
}

/** Makes a signed-in member past onboarding in Bengaluru, set up directly. */
export function setUpMember(id, name, gender) {
  psql(`update public.profiles set first_name = '${name}', gender = '${gender}',
          interested_in = array['${gender === "woman" ? "man" : "woman"}']::public.gender[],
          birth_date = '1996-02-03', city_code = 'blr', onboarding_state = 'active',
          area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar')
        where id = '${id}';
        insert into public.consents (user_id, purpose, notice_version, granted)
        values ('${id}', 'core_service', public.cfg('consent_notice_version') #>> '{}', true);`);
}

/** A staff account with one role, signed in with a password. */
export async function staffUser(call, env, role) {
  const email = `${role}-${Date.now()}-${randomInt(1e6)}@e2e.test`;
  const password = randomUUID();
  const created = await call("/auth/v1/admin/users", {
    token: env.SECRET_KEY,
    headers: { apikey: env.SECRET_KEY },
    body: { email, password, email_confirm: true },
  });
  psql(`insert into public.staff_roles (user_id, role) values ('${created.body.id}', '${role}')`);
  const signIn = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
  if (!signIn.body?.access_token) throw new Error(JSON.stringify(signIn.body));
  return { id: created.body.id, email, token: signIn.body.access_token };
}

/**
 * A token for an existing local user, signed with the local stack's secret. For
 * checks that need more members at once than sign-in rate limits allow.
 */
export function localToken(env, id) {
  const part = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const body = `${part({ alg: "HS256", typ: "JWT" })}.${part({
    sub: id,
    role: "authenticated",
    aud: "authenticated",
    exp: Math.floor(Date.now() / 1000) + 3600,
  })}`;
  return `${body}.${createHmac("sha256", env.JWT_SECRET).update(body).digest("base64url")}`;
}

/**
 * Listens on a member's own private channel over a real Realtime socket, as the
 * token's user, which is how the app does (supabase/migrations/0320). `member`
 * is whose channel; it is the token's own unless a check says otherwise. What
 * arrives is collected in `events`: {event, row}.
 */
export async function listen(env, token, member = subject(token), { private: closed = true } = {}) {
  const { createClient } = await import("@supabase/supabase-js");
  const supabase = createClient(env.API_URL, env.PUBLISHABLE_KEY, {
    accessToken: async () => token,
  });
  await supabase.realtime.setAuth(token);
  const events = [];
  let ready = false;
  let problem = null;
  const channel = supabase.channel(`member:${member}`, { config: { private: closed } });
  for (const event of ["message", "introductions", "dates"]) {
    channel.on("broadcast", { event }, (frame) => events.push({ event, row: frame.payload }));
  }
  channel.subscribe((status, error) => {
    if (status === "SUBSCRIBED") ready = true;
    else if (status === "CHANNEL_ERROR") problem = String(error?.message ?? status);
  });
  await until(() => ready || problem, 20, 100);
  return {
    ready,
    problem,
    events,
    /** What a client could try: saying something on the channel itself. */
    say: (event, payload) => channel.send({ type: "broadcast", event, payload }),
    close: async () => {
      await supabase.removeAllChannels();
      supabase.realtime.disconnect();
    },
  };
}

const subject = (token) =>
  JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString()).sub ?? "nobody";

let failures = 0;
export function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}

export function finish() {
  if (failures) console.error(`${failures} check(s) failed`);
  process.exit(failures ? 1 : 0);
}
