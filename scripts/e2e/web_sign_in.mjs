// Magic-link sign-in and role guards for the partner and admin web app.
// Run with the local stack and the web app up: npm run e2e:web
import { randomUUID } from "node:crypto";
import { chromium } from "playwright";
import { check, finish, psql, sleep, stackEnv } from "./lib.mjs";

const env = stackEnv();
const web = process.env.WEB_URL ?? "http://localhost:3000";
const TINY_JPEG = Buffer.from(
  "/9j/4AAQSkZJRgABAQAAAQABAAD/4QBuRXhpZgAATU0AKgAAAAgAAgEPAAIAAAAKAAAAJoglAAQAAAABAAAAMAAAAABFMkVDQU1FUkEAAAIAAQACAAAAAk4AAAAAAgAFAAAAAwAAAE4AAAAAAAAADAAAAAEAAAA6AAAAAQAAABEAAAAB/9sAQwANCQoLCggNCwoLDg4NDxMgFRMSEhMnHB4XIC4pMTAuKS0sMzpKPjM2RjcsLUBXQUZMTlJTUjI+WmFaUGBKUVJP/9sAQwEODg4TERMmFRUmTzUtNU9PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09P/8AAEQgAFAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/aAAwDAQACEQMRAD8Ay6KKK5DqCiiigD//2Q==",
  "base64",
);
const mailpit = env.MAILPIT_URL ?? env.INBUCKET_URL;

const createUser = async (email) => {
  const response = await fetch(`${env.API_URL}/auth/v1/admin/users`, {
    method: "POST",
    headers: {
      apikey: env.SECRET_KEY,
      authorization: `Bearer ${env.SECRET_KEY}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({ email, email_confirm: true }),
  });
  if (!response.ok) throw new Error(`could not create ${email}: ${response.status}`);
  return (await response.json()).id;
};
const clearMail = () => fetch(`${mailpit}/api/v1/messages`, { method: "DELETE" });
const mails = async () => (await (await fetch(`${mailpit}/api/v1/messages`)).json()).messages ?? [];
const linkFromNewestMail = async () => {
  for (let attempt = 0; attempt < 20; attempt++) {
    const [mail] = await mails();
    if (mail) {
      const full = await (await fetch(`${mailpit}/api/v1/message/${mail.ID}`)).json();
      return full.Text.match(/https?:\/\/\S*\/auth\/v1\/verify\?[^\s)]+/)[0];
    }
    await sleep(500);
  }
  throw new Error("no sign-in mail arrived");
};
const APPLICANT = "919800000042";
// The two members of the pair in the match review check.
const PAIR = ["919800000043", "919800000044"];
const cleanUp = () =>
  psql(`set storage.allow_delete_query = 'true';
        delete from storage.objects where bucket_id = 'photos' and name in (
          select ph.storage_path from public.photos ph
          join auth.users u on u.id = ph.user_id where u.phone = '${APPLICANT}');
        delete from public.introductions where a_id in (
          select id from auth.users where phone in ('${PAIR.join("','")}'));
        delete from public.match_runs where params ->> 'e2e' = 'web';
        delete from auth.users where phone in ('${APPLICANT}', '${PAIR.join("','")}')
          or email like '%@e2e.test';
        delete from public.partners where contact_email = 'host@e2e.test';`);

// A profile waiting for review, with three real photos in storage.
async function submittedProfile() {
  const id = randomUUID();
  psql(`insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
        values ('${id}', '00000000-0000-0000-0000-000000000000', 'authenticated',
                'authenticated', '${APPLICANT}', now());
        update public.profiles set first_name = 'Browser', gender = 'woman', city_code = 'blr',
          birth_date = date '1996-01-01', onboarding_state = 'profile_submitted',
          profile_submitted_at = now() where id = '${id}';
        insert into public.profile_prompts (user_id, prompt_id, answer, position)
        select '${id}', q.id, 'An answer for the reviewer to read.', q.n - 1
        from (select id, row_number() over (order by sort)::int as n from public.prompts limit 3) q;`);
  for (let position = 0; position < 3; position++) {
    const photo = `${id}/checked/${randomUUID()}.jpg`;
    const stored = await fetch(`${env.API_URL}/storage/v1/object/photos/${photo}`, {
      method: "POST",
      headers: {
        apikey: env.SECRET_KEY,
        authorization: `Bearer ${env.SECRET_KEY}`,
        "content-type": "image/jpeg",
      },
      body: TINY_JPEG,
    });
    if (!stored.ok) throw new Error(`could not store a photo: ${await stored.text()}`);
    psql(`insert into public.photos (user_id, storage_path, position)
          values ('${id}', '${photo}', ${position})`);
  }
  return id;
}

async function reviewAProfile(page, path) {
  const applicant = await submittedProfile();
  const state = () => psql(`select onboarding_state from public.profiles where id = '${applicant}'`);
  await page.goto(`${web}/admin/review`);
  const card = page.getByRole("article").filter({ hasText: "Browser," });
  check("the reviewer sees the submitted profile", (await card.count()) === 1, await card.count());
  await page.waitForLoadState("networkidle");
  const loaded = await card.locator("img").evaluateAll(
    (images) => images.filter((i) => i.complete && i.naturalWidth > 0).length,
  );
  check("with its photos", loaded === 3, loaded);

  await card.getByRole("button", { name: "Request changes" }).click();
  await page.waitForURL(/error=reason_required/);
  check("changes need a reason", state() === "profile_submitted", state());
  await card.getByRole("textbox").fill("Add a photo without sunglasses.");
  await card.getByRole("button", { name: "Request changes" }).click();
  await page.waitForURL((url) => url.pathname === "/admin/review" && !url.search);
  check("requesting changes sends it back", state() === "rejected", state());

  psql(`update public.profiles set onboarding_state = 'profile_submitted' where id = '${applicant}'`);
  await page.goto(`${web}/admin/review`);
  await card.getByRole("button", { name: "Approve" }).click();
  await page.waitForLoadState("networkidle");
  await sleep(500);
  check("approving approves it", ["approved", "active"].includes(state()), state());
  check("still on the admin side", path() === "/admin/review", path());
}

// A run with one pair waiting, made directly: the engine has its own check.
function proposedPair() {
  const [a, b] = [randomUUID(), randomUUID()].sort();
  for (const [id, phone, name, gender] of [
    [a, PAIR[0], "Meera", "woman"],
    [b, PAIR[1], "Karan", "man"],
  ]) {
    psql(`insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
          values ('${id}', '00000000-0000-0000-0000-000000000000', 'authenticated',
                  'authenticated', '${phone}', now());
          update public.profiles set first_name = '${name}', gender = '${gender}',
            city_code = 'blr', birth_date = date '1996-01-01', onboarding_state = 'active'
          where id = '${id}';`);
  }
  psql(`with run as (
          insert into public.match_runs
            (city_code, kind, week_start, params, status, pool_size, pairs_proposed)
          values ('blr', 'weekly', (now() at time zone 'Asia/Kolkata')::date, '{"e2e":"web"}',
                  'proposed', 2, 1)
          returning id)
        insert into public.introductions
          (run_id, city_code, a_id, b_id, final_score, note_for_a, note_for_b)
        select id, 'blr', '${a}', '${b}', 0.81, 'You both cook.', 'You both cook.' from run`);
  const column = (name) => psql(`select ${name} from public.introductions where a_id = '${a}'`);
  return column;
}

async function reviewAMatch(page) {
  const column = proposedPair();
  const status = () => column("status");
  await page.goto(`${web}/admin/matches`);
  const card = page.getByRole("article").filter({ hasText: "Meera" });
  check("the reviewer sees the proposed pair", (await card.count()) === 1, await card.count());

  await card.getByLabel(/Note Meera/).fill("Call me on 98765 43210");
  await card.getByRole("button", { name: "Save notes" }).click();
  await page.waitForURL(/error=contains_contact_details/);
  check("a note with a number is refused", status() === "proposed", status());

  await card.getByLabel(/Note Meera/).fill("You both bake on Sundays.");
  await card.getByRole("button", { name: "Approve", exact: true }).click();
  await page.waitForURL((url) => !url.searchParams.has("error"));
  await card.getByRole("heading", { name: /approved/ }).waitFor();
  check("approving the pair approves it", status() === "approved", status());
  check("with the note as typed", column("note_for_a") === "You both bake on Sundays.",
    column("note_for_a"));

  await page.getByRole("button", { name: "Run this week's matching" }).click();
  await page.waitForURL(/error=/);
  const alert = await page.getByRole("main").getByRole("alert").innerText();
  check("an engine that is down is said plainly", /engine didn't answer/.test(alert), alert);
}

const browser = await chromium.launch();
try {
  cleanUp();
  await clearMail();
  const staffId = await createUser("staff@e2e.test");
  psql(`insert into public.staff_roles (user_id, role) values ('${staffId}', 'owner')`);

  const page = await browser.newPage();
  const path = () => new URL(page.url()).pathname;
  const ask = async (email) => {
    await page.goto(`${web}/login`);
    await page.getByLabel("Work email").fill(email);
    await page.getByRole("button", { name: "Email me a link" }).click();
    await page.waitForURL(/status=/);
    return page.getByRole("status").innerText();
  };

  await page.goto(`${web}/admin`);
  check("signed out, /admin goes to login", path() === "/login", path());

  const unknown = await ask("nobody@e2e.test");
  await sleep(1500);
  check("an uninvited address gets no mail", (await mails()).length === 0, await mails());
  const created = psql("select count(*) from auth.users where email = 'nobody@e2e.test'");
  check("and no account", created === "0", created);

  const known = await ask("staff@e2e.test");
  check("the page answers both the same way", known === unknown, { unknown, known });
  await page.goto(await linkFromNewestMail());
  check("the link signs staff in to /admin", path() === "/admin", path());
  await reviewAProfile(page, path);
  await reviewAMatch(page);
  await page.goto(`${web}/partner`);
  check("staff without a partner cannot open /partner", path() === "/no-access", path());

  psql(`update public.staff_roles set revoked_at = now() where user_id = '${staffId}'`);
  await page.goto(`${web}/admin`);
  check("revoking the role takes effect at once", path() === "/no-access", path());
  await page.getByRole("button", { name: "Sign out" }).click();
  await page.waitForURL(/login/);
  await page.goto(`${web}/admin`);
  check("after signing out, back to login", path() === "/login", path());

  const hostId = await createUser("host@e2e.test");
  psql(`with p as (
          insert into public.partners (name, kind, city_code, contact_email)
          values ('E2E Cafe', 'cafe', 'blr', 'host@e2e.test') returning id)
        insert into public.partner_users (user_id, partner_id) select '${hostId}', id from p`);
  await clearMail();
  await ask("host@e2e.test");
  await page.goto(await linkFromNewestMail());
  check("a partner lands on /partner", path() === "/partner", path());
  await page.goto(`${web}/admin`);
  check("a partner cannot open /admin", path() === "/no-access", path());
} finally {
  await browser.close();
  cleanUp();
}
finish();
