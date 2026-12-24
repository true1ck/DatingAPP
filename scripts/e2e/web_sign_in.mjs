// Magic-link sign-in and role guards for the partner and admin web app.
// Run with the local stack and the web app up: npm run e2e:web
import { chromium } from "playwright";
import {
  check,
  cleanUp,
  clearMail,
  createStaff,
  createUser,
  finish,
  linkFromNewestMail,
  mails,
  proposedPair,
  psql,
  signInWithLink,
  sleep,
  submittedProfile,
  web,
} from "./web/lib.mjs";

const APPLICANT = "919800000042";
// The two members of the pair in the match review check.
const PAIR = ["919800000043", "919800000044"];
const APPLICANT_TWO = "919800000045";
const PHONES = [APPLICANT, APPLICANT_TWO, ...PAIR];

async function reviewAProfile(page, path) {
  const applicant = await submittedProfile(APPLICANT);
  const state = () => psql(`select onboarding_state from public.profiles where id = '${applicant}'`);
  const card = page.getByRole("article").filter({ hasText: "Browser," });
  // One profile is open at a time: pick ours from the queue.
  const open = async () => {
    await page.goto(`${web}/admin/review`);
    await page
      .getByRole("navigation", { name: "Waiting profiles" })
      .getByRole("link", { name: /Browser,/ })
      .click();
    await page.waitForURL(/id=/);
  };
  await open();
  check("the reviewer sees the submitted profile", (await card.count()) === 1, await card.count());
  await page.waitForLoadState("networkidle");
  const loaded = await card.locator("img").evaluateAll(
    (images) => images.filter((i) => i.complete && i.naturalWidth > 0).length,
  );
  check("with its photos", loaded === 3, loaded);

  await card.getByRole("button", { name: "Request changes" }).click();
  await card.getByRole("alert").waitFor();
  check("changes need a reason", state() === "profile_submitted", state());
  await card.getByRole("textbox").fill("Add a photo without sunglasses.");
  await card.getByRole("button", { name: "Reject" }).click();
  await card.getByRole("alert").filter({ hasText: "Tick the box" }).waitFor();
  check("a refusal for good takes its own tick, and keeps the words",
    state() === "profile_submitted" &&
      (await card.getByRole("textbox").inputValue()) === "Add a photo without sunglasses.", state());
  await card.getByRole("button", { name: "Request changes" }).click();
  await page.waitForURL((url) => url.pathname === "/admin/review" && url.searchParams.has("done"));
  check("requesting changes sends it back", state() === "rejected", state());

  psql(`update public.profiles set onboarding_state = 'profile_submitted' where id = '${applicant}'`);
  await open();
  await card.getByRole("button", { name: "Approve" }).click();
  await page.waitForLoadState("networkidle");
  await sleep(500);
  check("approving approves it", ["approved", "active"].includes(state()), state());
  check("still on the admin side", path() === "/admin/review", path());
}

async function reviewAMatch(page) {
  const column = await proposedPair(PAIR);
  const status = () => column("status");
  await page.goto(`${web}/admin/matches`);
  const card = page.getByRole("article").filter({ hasText: "Meera" });
  // The page streams in behind a loading line.
  await card.waitFor();
  check("the reviewer sees the proposed pair", (await card.count()) === 1, await card.count());

  await card.getByLabel(/Note Meera/).fill("Call me on 98765 43210");
  await card.getByRole("button", { name: "Save notes" }).click();
  await card.getByRole("alert").waitFor();
  check("a note with a number is refused and stays in its box",
    status() === "proposed" &&
      (await card.getByLabel(/Note Meera/).inputValue()) === "Call me on 98765 43210", status());

  await card.getByLabel(/Note Meera/).fill("You both bake on Sundays.");
  await card.getByRole("button", { name: "Approve", exact: true }).click();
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
  cleanUp(PHONES);
  await clearMail();
  const staffId = await createStaff("staff@e2e.test", "owner");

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
  const press = async (target, link) => {
    await target.goto(link);
    await target.getByRole("button", { name: "Sign in" }).click();
    await target.waitForURL((url) => !url.pathname.startsWith("/auth/") && url.pathname !== "/home");
  };
  await press(page, await linkFromNewestMail());
  check("the link signs staff in to /admin", path() === "/admin", path());
  await reviewAProfile(page, path);
  await reviewAMatch(page);
  await page.goto(`${web}/partner`);
  check("staff without a partner cannot open /partner", path() === "/no-access", path());

  // A page left open is no use after the role is gone: the action checks again.
  const waiting = await submittedProfile(APPLICANT_TWO, "Stale");
  await page.goto(`${web}/admin/review`);
  await page
    .getByRole("navigation", { name: "Waiting profiles" })
    .getByRole("link", { name: /Stale,/ })
    .click();
  await page.waitForURL(/id=/);
  psql(`update public.staff_roles set revoked_at = now() where user_id = '${staffId}'`);
  await page.getByRole("button", { name: "Approve" }).click();
  await page.waitForURL(/no-access/);
  const after = psql(`select onboarding_state from public.profiles where id = '${waiting}'`);
  check("a revoked reviewer's button does nothing", after === "profile_submitted", after);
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
  // Asked for on the laptop, read and opened on the phone.
  const phone = await (await browser.newContext()).newPage();
  const onPhone = () => new URL(phone.url()).pathname;
  await press(phone, await linkFromNewestMail());
  check("a mailed link works on a device that didn't ask for it", onPhone() === "/partner", onPhone());

  await signInWithLink(page, "host@e2e.test");
  await page.goto(`${web}/partner`);
  check("a partner lands on /partner", path() === "/partner", path());
  await page.goto(`${web}/admin`);
  check("a partner cannot open /admin", path() === "/no-access", path());
  await page.getByRole("button", { name: "Sign out" }).click();
  await page.waitForURL(/login/);
  await phone.reload();
  check("signing out on one device leaves the other signed in", onPhone() === "/partner", onPhone());
} finally {
  await browser.close();
  cleanUp(PHONES);
}
finish();
