// A member takes a copy of her data, writes to the team, deletes her account
// with a date booked, signs in again and brings it back; one asked to agree
// again takes her data and leaves without agreeing; a banned one appeals.
// All in the web build of the app against the real server.
//
//   supabase start, then in apps/mobile:
//     flutter build web --release --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/privacy.mjs      # from the repository root
//
// SHOTS=<folder> keeps screenshots. WEB_DIR points at another build.
// FAKES_PORT moves the SMS stand-in, as supabase/functions/.env then must too.
import { readFile } from "node:fs/promises";
import { chromium } from "playwright";
import { check, finish, functionEnv, smsCode, startFakes, until } from "../lib.mjs";
import { App } from "./driver.mjs";
import {
  call, createMember, createVenue, openApp, psql, serveApp,
} from "./support.mjs";

const shots = process.env.SHOTS;
const one = (sql) => psql(sql).split("\n")[0];

/** The job the database's own schedule runs every minute. */
async function buildCopies() {
  const answer = await call("/functions/v1/export-build", {
    headers: { "x-cron-secret": functionEnv().CRON_SECRET },
  });
  if (answer.status !== 200) throw new Error(`export-build: ${JSON.stringify(answer.body)}`);
}

const app = await serveApp();
const browser = await chromium.launch();
let tab;
let venue;
try {
  await startFakes();
  venue = createVenue("Banyan Cafe", { test: false });
  const asha = await createMember({ name: "Asha", gender: "woman", state: "active", prefix: "9198" });
  const ravi = await createMember({ name: "Ravi", gender: "man", state: "active", prefix: "9198" });
  const slot = one(`insert into public.venue_slots (venue_id, starts_at, capacity)
    values ('${venue}', date_trunc('hour', now()) + interval '5 days', 5) returning id`);
  const intro = one(`insert into public.introductions (city_code, a_id, b_id, status,
      note_for_a, note_for_b, sent_at, expires_at, mutual_at)
    values ('blr', least('${asha.id}'::uuid, '${ravi.id}'), greatest('${asha.id}'::uuid, '${ravi.id}'),
      'mutual', 'a', 'b', now(), now() + interval '48 hours', now()) returning id`);
  const date = one(`insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
    values ('${intro}', '{}', now(), now() + interval '72 hours') returning id`);
  psql(`select public.slot_take('${slot}');
    update public.dates set status = 'booked', confirmed_at = now(), slot_id = '${slot}'
    where id = '${date}'`);

  const page = await openApp(browser, app, asha, "/you/privacy");
  tab = new App(page.context(), app.url, shots);
  tab.page = page;
  page.on("pageerror", (error) => tab.errors.push(String(error)));

  // ---- A copy of her data ----------------------------------------------------
  await tab.see("News and offers");
  await page.mouse.wheel(0, 2000);
  await tab.tap("Request my data");
  await tab.see("Your copy is being prepared");
  await tab.shot("01-export-asked");
  check("asking for a copy reaches the server", psql(
    `select status from public.data_requests where user_id = '${asha.id}' and kind = 'export'`,
  ) === "pending");

  await buildCopies();
  await until(() => psql(
    `select status from public.data_requests where user_id = '${asha.id}' and kind = 'export'`,
  ) === "done", 30);
  await page.reload();
  await tab.see("News and offers");
  await page.mouse.wheel(0, 2000);
  await tab.see("Your copy is ready");
  await tab.shot("02-export-ready");
  const [download] = await Promise.all([
    page.waitForEvent("download", { timeout: 30_000 }),
    tab.tap(/^Download$/),
  ]);
  // A page to read, with the same data inside it.
  const text = await readFile(await download.path(), "utf8");
  const copy = JSON.parse(text.match(/<script type="application\/json" id="data">(.*?)<\/script>/s)?.[1] ?? "{}");
  check("and the file downloads as a page, with her profile and her date",
    download.suggestedFilename() === "mila-data.html" && text.includes("<h2>Your profile</h2>") &&
      copy.profile.first_name === "Asha" && copy.dates[0]?.venue === "Banyan Cafe",
    { name: download.suggestedFilename(), keys: Object.keys(copy) });

  // ---- Writing to the team ---------------------------------------------------
  await page.goto(`${app.url}/you/help/contact`);
  await tab.see("Send message");
  await tab.choose("Payments and refunds");
  await tab.type("Your message", "Was I charged twice for this date?");
  await tab.tap("Send message");
  await tab.see(/Your reference is ML-[A-Z0-9]{6}/);
  await tab.shot("03-support-sent");
  const request = psql(`select reference || '|' || topic || '|' || message
    from public.support_requests where user_id = '${asha.id}'`);
  check("the message is in the support inbox with that reference",
    /^ML-[A-Z0-9]{6}\|payment\|Was I charged twice for this date\?$/.test(request), request);
  await tab.see(request.split("|")[0]);

  // ---- Deleting, with a date booked ------------------------------------------
  // Walked to, not loaded: the dates tab stays alive behind, listening for
  // changes, as it would be on a phone.
  await page.goto(`${app.url}/dates`);
  await tab.see("Banyan Cafe");
  // A tab says what is unread after its name.
  await tab.tap(/^You(,|$)/, "tab");
  await tab.see("Edit profile");
  await tab.tap(/^Privacy$/);
  await tab.see("News and offers");
  await tab.tap(/^Delete my account/);
  await tab.see("erased after 30 days");
  await tab.shot("04-delete");
  await tab.type("Type DELETE to confirm", "DELETE");
  await tab.tap("Delete my account");
  await tab.see("You have a date soon. Deleting now cancels it.");
  await tab.shot("05-delete-date-booked");
  check("nothing is deleted before she says so again", one(
    `select onboarding_state from public.profiles where id = '${asha.id}'`,
  ) === "active");
  await tab.tap("Delete and cancel my date");
  await tab.see("Your account is closed.");
  // Anything else still running on the screen must not take this away.
  await page.waitForTimeout(4000);
  await tab.see("Your account is closed.");
  await tab.shot("06-deleted");
  check("the account is closed", one(
    `select onboarding_state from public.profiles where id = '${asha.id}'`,
  ) === "deleted");
  check("and the date cancelled", one(
    `select status from public.dates where id = '${date}'`,
  ) === "cancelled");
  await tab.tap(/^Done$/);
  await tab.arrive("/welcome");
  check("closing the account signs out", true);

  // ---- Coming back -------------------------------------------------------------
  psql("delete from public.sms_sends");
  await tab.tap("I already have an account");
  await tab.arrive("/auth/phone");
  const digits = asha.phone.slice(2);
  await tab.type("Mobile number", digits);
  await tab.tap("Send code");
  await tab.arrive("/auth/otp");
  await tab.type("Code from the SMS", await smsCode(`+${asha.phone}`));
  await tab.arrive("/restore");
  await tab.see("It will be erased on");
  await tab.shot("07-restore");
  await tab.tap("Bring it back");
  await tab.arrive("/intros");
  check("signing in again brings the account back", one(
    `select onboarding_state || ' ' || (erase_after is null) from public.profiles
     where id = '${asha.id}'`,
  ) === "active true");
  await tab.shot("08-restored");

  // ---- Asked to agree again, and not wanting to --------------------------------
  const meena = await createMember({ name: "Meena", gender: "woman", state: "active", prefix: "9198" });
  // Her latest agreement is to an earlier notice.
  psql(`insert into public.consents (user_id, purpose, notice_version, granted)
        values ('${meena.id}', 'core_service', 'before', true)`);
  const asked = await openApp(browser, app, meena, "/you/privacy");
  const unagreed = new App(asked.context(), app.url, shots);
  unagreed.page = asked;
  asked.on("pageerror", (error) => tab.errors.push(String(error)));
  // Loaded cold, the privacy address opens the page that is still hers.
  await unagreed.arrive("/account/data");
  await unagreed.tap("Request my data");
  await unagreed.see("Your copy is being prepared");
  check("she can ask for her data without agreeing", one(
    `select status from public.data_requests where user_id = '${meena.id}' and kind = 'export'`,
  ) === "pending");
  await asked.goto(`${app.url}/consent`);
  await unagreed.see("What changed");
  await unagreed.see("We now say that we keep the name on your ID.");
  await unagreed.shot("09-asked-again");
  await unagreed.tap("Delete my account");
  await unagreed.see("erased after 30 days");
  await unagreed.type("Type DELETE to confirm", "DELETE");
  await unagreed.tap("Delete my account");
  await unagreed.see("Your account is closed.");
  check("and delete the account without agreeing", one(
    `select onboarding_state from public.profiles where id = '${meena.id}'`,
  ) === "deleted" && one(`select notice_version from public.consents
    where user_id = '${meena.id}' order by created_at desc limit 1`) === "before");

  // ---- A closed account can still write --------------------------------------
  const banned = await createMember({ name: "Nina", gender: "woman", state: "banned" });
  const closed = await openApp(browser, app, banned, "/you");
  const nina = new App(closed.context(), app.url, shots);
  nina.page = closed;
  await nina.arrive("/blocked");
  await nina.tap("Write to us");
  await nina.type("What should we know?", "Please look at this again, I think it is a mistake.");
  await nina.type("Your email", "nina@example.in");
  await nina.tap(/^Send$/);
  await nina.see(/Your reference is ML-[A-Z0-9]{6}/);
  await nina.shot("10-blocked-appeal");
  check("a closed account's appeal reaches the inbox", one(
    `select count(*) from public.support_requests where user_id = '${banned.id}'`,
  ) === "1");
  check("with an address to answer at", one(
    `select email from public.private_details where user_id = '${banned.id}'`,
  ) === "nina@example.in");
  await nina.tap("Sign out");
  await nina.arrive("/welcome");
  check("and it can sign out", true);

  check("no page errors", tab.errors.length === 0, tab.errors);
} catch (error) {
  check("the run finishes", false, String(error));
  if (tab?.page) await tab.shot("failure").catch(() => {});
} finally {
  // A café that real members can be offered must not outlive the run.
  if (venue) psql(`update public.venues set is_active = false where id = '${venue}'`);
  await browser.close();
  app.close();
}
finish();
