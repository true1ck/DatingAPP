// Magic-link sign-in and role guards for the partner and admin web app.
// Run with the local stack and the web app up: npm run e2e:web
import { chromium } from "playwright";
import { check, finish, psql, sleep, stackEnv } from "./lib.mjs";

const env = stackEnv();
const web = process.env.WEB_URL ?? "http://localhost:3000";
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
const cleanUp = () =>
  psql(`delete from auth.users where email like '%@e2e.test';
        delete from public.partners where contact_email = 'host@e2e.test';`);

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
