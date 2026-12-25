// Shared by the web app's browser checks. Local stack only.
import AxeBuilder from "@axe-core/playwright";
import { execFileSync } from "node:child_process";
import { createHmac, randomUUID } from "node:crypto";
import { mkdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { check, sleep, stackEnv } from "../lib.mjs";

export { check, finish, sleep } from "../lib.mjs";

export const env = stackEnv();
export const web = process.env.WEB_URL ?? "http://localhost:3000";
const mailpit = env.MAILPIT_URL ?? env.INBUCKET_URL;

// The stack `supabase status` talks to, which needn't be the default one.
const workdir =
  process.env.SUPABASE_WORKDIR ?? fileURLToPath(new URL("../../../", import.meta.url));
export const stackConfig = readFileSync(join(workdir, "supabase/config.toml"), "utf8");
const project = /^project_id\s*=\s*"([^"]+)"/m.exec(stackConfig)?.[1];
if (!project) throw new Error(`No project_id in ${workdir}/supabase/config.toml`);

export function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", `supabase_db_${project}`, "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1"],
    { input: sql, encoding: "utf8" },
  ).trim();
}

const admin = (path, body, headers = {}) =>
  fetch(`${env.API_URL}${path}`, {
    method: "POST",
    headers: {
      apikey: env.SECRET_KEY,
      authorization: `Bearer ${env.SECRET_KEY}`,
      "content-type": "application/json",
      ...headers,
    },
    body,
  });

export async function createUser(email) {
  const response = await admin("/auth/v1/admin/users", JSON.stringify({ email, email_confirm: true }));
  if (!response.ok) throw new Error(`could not create ${email}: ${response.status}`);
  return (await response.json()).id;
}

/** A member who can really sign in by phone code. */
export async function createPhoneUser(phone) {
  const response = await admin("/auth/v1/admin/users", JSON.stringify({ phone, phone_confirm: true }));
  if (!response.ok) throw new Error(`could not create ${phone}: ${response.status}`);
  return (await response.json()).id;
}

export async function createStaff(email, role) {
  const id = await createUser(email);
  psql(`insert into public.staff_roles (user_id, role) values ('${id}', '${role}')`);
  return id;
}

/** Signs in with a hand-over link, as `mila staff link` makes them. */
export async function signInWithLink(page, email) {
  const response = await admin("/auth/v1/admin/generate_link", JSON.stringify({ type: "magiclink", email }));
  if (!response.ok) throw new Error(`no link for ${email}: ${response.status}`);
  const token = (await response.json()).hashed_token;
  await page.goto(`${web}/auth/callback?token_hash=${token}&type=magiclink`);
  await page.getByRole("button", { name: "Sign in" }).click();
  await page.waitForURL((url) => !url.pathname.startsWith("/auth/"));
  // /home sends someone with one role straight on: wait for where they end up.
  await page.getByRole("heading", { level: 1 }).filter({ hasNotText: "One more step" }).waitFor();
}

export const clearMail = () => fetch(`${mailpit}/api/v1/messages`, { method: "DELETE" });
export const mails = async () =>
  (await (await fetch(`${mailpit}/api/v1/messages`)).json()).messages ?? [];
export async function linkFromNewestMail() {
  for (let attempt = 0; attempt < 20; attempt++) {
    const [mail] = await mails();
    if (mail) {
      const full = await (await fetch(`${mailpit}/api/v1/message/${mail.ID}`)).json();
      return full.Text.match(/https?:\/\/\S*\/auth\/confirm\?token_hash=[^\s)\]]+/)[0];
    }
    await sleep(500);
  }
  throw new Error("no sign-in mail arrived");
}

/** Runs SQL as a member, through the same functions the app calls. */
export function as(id, expression) {
  const out = psql(`begin;
    select set_config('request.jwt.claims', '{"sub":"${id}","role":"authenticated"}', true);
    set local role authenticated;
    select 'answer:' || coalesce((${expression})::text, '');
    commit;`);
  return out.split("\n").find((line) => line.startsWith("answer:")).slice(7);
}

// A small plain JPEG, enough for a photo to load.
export const TINY_JPEG = Buffer.from(
  "/9j/4AAQSkZJRgABAQAAAQABAAD/4QBuRXhpZgAATU0AKgAAAAgAAgEPAAIAAAAKAAAAJoglAAQAAAABAAAAMAAAAABFMkVDQU1FUkEAAAIAAQACAAAAAk4AAAAAAgAFAAAAAwAAAE4AAAAAAAAADAAAAAEAAAA6AAAAAQAAABEAAAAB/9sAQwANCQoLCggNCwoLDg4NDxMgFRMSEhMnHB4XIC4pMTAuKS0sMzpKPjM2RjcsLUBXQUZMTlJTUjI+WmFaUGBKUVJP/9sAQwEODg4TERMmFRUmTzUtNU9PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09P/8AAEQgAFAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/aAAwDAQACEQMRAD8Ay6KKK5DqCiiigD//2Q==",
  "base64",
);

/** What everyone past sign-up has on record; without it nobody is introduced. */
const agree = (id) =>
  psql(`insert into public.consents (user_id, purpose, notice_version, granted)
        values ('${id}', 'core_service', public.cfg('consent_notice_version') #>> '{}', true)`);

export async function member(phone, columns) {
  const id = randomUUID();
  psql(`insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
        values ('${id}', '00000000-0000-0000-0000-000000000000', 'authenticated',
                'authenticated', '${phone}', now());
        update public.profiles set ${columns} where id = '${id}';`);
  agree(id);
  return id;
}

/** A profile waiting for review, with three real photos in storage. */
export async function submittedProfile(phone, name = "Browser") {
  const id = await member(
    phone,
    `first_name = '${name}', gender = 'woman', city_code = 'blr', birth_date = date '1996-01-01',
     onboarding_state = 'profile_submitted', profile_submitted_at = now()`,
  );
  psql(`insert into public.profile_prompts (user_id, prompt_id, answer, position)
        select '${id}', q.id, 'An answer for the reviewer to read.', q.n - 1
        from (select id, row_number() over (order by sort)::int as n from public.prompts limit 3) q;`);
  for (let position = 0; position < 3; position++) await storePhoto(id, position);
  return id;
}

/** A real picture in storage, on a member's profile. */
export async function storePhoto(id, position) {
  const photo = `${id}/checked/${randomUUID()}.jpg`;
  const stored = await admin(`/storage/v1/object/photos/${photo}`, TINY_JPEG, {
    "content-type": "image/jpeg",
  });
  if (!stored.ok) throw new Error(`could not store a photo: ${await stored.text()}`);
  psql(`insert into public.photos (user_id, storage_path, position)
        values ('${id}', '${photo}', ${position})`);
}

/**
 * A run with one pair waiting, made directly: the engine has its own check.
 * Manual, because a city has only one weekly run per date.
 */
export async function proposedPair([phoneA, phoneB]) {
  const ids = [randomUUID(), randomUUID()].sort();
  for (const [id, phone, name, gender] of [
    [ids[0], phoneA, "Meera", "woman"],
    [ids[1], phoneB, "Karan", "man"],
  ]) {
    psql(`insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
          values ('${id}', '00000000-0000-0000-0000-000000000000', 'authenticated',
                  'authenticated', '${phone}', now());
          update public.profiles set first_name = '${name}', gender = '${gender}',
            city_code = 'blr', birth_date = date '1996-01-01', onboarding_state = 'active'
          where id = '${id}';`);
    agree(id);
  }
  const [a, b] = ids;
  psql(`with run as (
          insert into public.match_runs
            (city_code, kind, week_start, params, status, pool_size, pairs_proposed)
          values ('blr', 'manual', (now() at time zone 'Asia/Kolkata')::date, '{"e2e":"web"}',
                  'proposed', 2, 1)
          returning id)
        insert into public.introductions
          (run_id, city_code, a_id, b_id, final_score, note_for_a, note_for_b)
        select id, 'blr', '${a}', '${b}', 0.81, 'You both cook.', 'You both cook.' from run`);
  return (name) => psql(`select ${name} from public.introductions where a_id = '${a}'`);
}

// Only these checks' own accounts: other suites leave theirs in the same stack.
const EMAILS = ["staff", "nobody", "host", "owner", "support", "second", "cafe", "both", "ops", "matcher", "safety", "invitee"]
  .map((name) => `'${name}@e2e.test'`)
  .join(",");

/** Removes everything these checks make, for the phone numbers given. */
export function cleanUp(phones) {
  const list = phones.map((p) => `'${p}'`).join(",");
  psql(`set storage.allow_delete_query = 'true';
        delete from storage.objects where bucket_id = 'photos' and name in (
          select ph.storage_path from public.photos ph
          join auth.users u on u.id = ph.user_id where u.phone in (${list}));
        delete from public.moderation_queue where user_id in (
          select id from auth.users where phone in (${list}));
        delete from public.introductions where a_id in (
          select id from auth.users where phone in (${list}));
        delete from public.match_runs where params ->> 'e2e' = 'web';
        delete from public.ops_alerts where dedupe_key like 'e2e-web%';
        -- Members before staff: one statement for both can't unpick what a check
        -- of theirs says about the staff who made it.
        delete from auth.users where phone in (${list});
        delete from auth.users where email in (${EMAILS});
        delete from public.partners where contact_email in (${EMAILS});`);
}

const shots = process.env.SHOTS;

/**
 * Accessibility, one heading, no sideways scroll at three widths, and (with
 * SHOTS=<folder>) screenshots.
 */
export async function look(page, name) {
  if (shots) mkdirSync(shots, { recursive: true });
  await page.waitForLoadState("networkidle");
  const headings = await page.getByRole("heading", { level: 1 }).count();
  check(`${name}: one main heading`, headings === 1, headings);
  const { violations } = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"])
    .analyze();
  check(
    `${name}: no accessibility violations`,
    violations.length === 0,
    violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).slice(0, 4).join(", ")}`),
  );
  const size = page.viewportSize();
  for (const [width, height] of [[360, 780], [768, 1024], [1280, 900]]) {
    await page.setViewportSize({ width, height });
    const extra = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    check(`${name}: fits a ${width}px screen`, extra <= 0, extra);
    if (shots) await page.screenshot({ path: `${shots}/${name}-${width}.png`, fullPage: true });
  }
  await page.setViewportSize(size);
}

/** Collects what the page's script policy blocked. */
export async function watchPolicy(page) {
  const blocked = [];
  page.on("console", (message) => {
    if (/Content Security Policy/i.test(message.text())) blocked.push(message.text());
  });
  await page.exposeFunction("reportBlocked", (what) => blocked.push(what));
  await page.addInitScript(() => {
    document.addEventListener("securitypolicyviolation", (event) =>
      window.reportBlocked(`${event.violatedDirective} ${event.blockedURI}`),
    );
  });
  return blocked;
}

/** The current code for an authenticator secret (RFC 6238). */
export function totp(secret, at = Date.now()) {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
  const bits = [...secret.replace(/=+$/, "").toUpperCase()]
    .map((c) => alphabet.indexOf(c).toString(2).padStart(5, "0"))
    .join("");
  const key = Buffer.from((bits.match(/.{8}/g) ?? []).map((byte) => parseInt(byte, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(at / 30000)));
  const digest = createHmac("sha1", key).update(counter).digest();
  const offset = digest.at(-1) & 0xf;
  return String((digest.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, "0");
}
