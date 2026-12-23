// Events in a real browser against the local stack: the list, a reservation,
// the ticket (also with the server out of reach), a check-in through the
// host's own call, the waiting list, giving a place up, picks, blocking from
// the picks, and a cancelled event.
//
//   supabase start, then in apps/mobile:
//     flutter build web --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/events.mjs
//
// SHOTS=<folder> keeps screenshots. WEB_DIR points at another build.
import { randomBytes, randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright";
import { check, finish } from "../lib.mjs";
import {
  call, createMember, env, openApp, picture, press, psql, rpc,
  said, screenText, see, serveApp, sleep,
} from "./support.mjs";

const shots = process.env.SHOTS;
if (shots) mkdirSync(shots, { recursive: true });
const shot = async (page, name) => {
  await sleep(1200); // Let transitions and pictures settle.
  if (shots) await page.screenshot({ path: `${shots}/${name}.png` });
};

async function until(name, test, timeout = 30_000) {
  const end = Date.now() + timeout;
  for (;;) {
    if (await test()) return;
    if (Date.now() > end) throw new Error(`timed out waiting for ${name}`);
    await sleep(250);
  }
}

const first = (sql) => psql(sql).split("\n")[0];
const gone = (page, text) => until(`${text} to go`, async () => (await said(page, text).count()) === 0);
const face = (page, name) =>
  page.getByRole("checkbox", { name }).or(page.getByRole("button", { name })).first();
const api = `${env.API_URL}/**`;

const secret = { apikey: env.SECRET_KEY, authorization: `Bearer ${env.SECRET_KEY}` };

async function upload(bucket, path, bytes) {
  const answer = await fetch(`${env.API_URL}/storage/v1/object/${bucket}/${path}`, {
    method: "POST",
    headers: { ...secret, "content-type": "image/jpeg" },
    body: bytes,
  });
  if (!answer.ok) throw new Error(`upload ${bucket}/${path}: ${await answer.text()}`);
}

async function createHost(partner) {
  const email = `host-${randomBytes(6).toString("hex")}@e2e.test`;
  const password = `Pw-${randomBytes(12).toString("hex")}`;
  const made = await call("/auth/v1/admin/users", {
    body: { email, password, email_confirm: true },
    headers: secret,
  });
  if (made.status !== 200) throw new Error(`no host: ${JSON.stringify(made.body)}`);
  psql(`insert into public.partner_users (user_id, partner_id) values ('${made.body.id}', '${partner}')`);
  const session = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
  return { session: session.body };
}

const app = await serveApp();
const browser = await chromium.launch();
const painter = await browser.newPage();
let page;
try {
  const tag = randomBytes(3).toString("hex");
  const partner = first(`insert into public.partners (name, kind, city_code, contact_email,
      vetted_at, vetting)
    values ('Lake Run Club ${tag}', 'run_club', 'blr', 'club@e2e.test', now(),
      '{"video_call": true, "two_references": true, "venue_permission": true, "code_of_conduct": true}')
    returning id`);
  const venue = first(`insert into public.venues (name, city_code, area_id, address, is_test)
    select 'Lantern Cafe ${tag}', 'blr', id, '4 Museum Road', true from public.areas
    where city_code = 'blr' order by name limit 1 returning id`);
  // Nothing from an earlier run may be in the way.
  psql(`update public.events set cancelled_at = now() where is_test and cancelled_at is null`);

  const event = (title, startsIn, { capacity = 20, description = "Bring yourself." } = {}) =>
    first(`insert into public.events (partner_id, city_code, venue_id, title, description,
        starts_at, ends_at, capacity, age_min, age_max, target_women_share, price_paise,
        approved_at, is_test)
      values ('${partner}', 'blr', '${venue}', '${title}', '${description}',
        date_trunc('minute', now()) + interval '${startsIn}',
        date_trunc('minute', now()) + interval '${startsIn}' + interval '3 hours',
        ${capacity}, 23, 40, null, 30000, now(), true) returning id`);

  const run = event("Sunday run and coffee", "5 days", {
    description: "Five easy kilometres round the lake, then filter coffee. All paces.",
  });
  const full = event("Board games evening", "9 days", { capacity: 2 });
  const swap = event("Book swap on the terrace", "20 days");
  const past = event("Pottery for beginners", "-5 hours");

  const asha = await createMember({ name: "Asha", gender: "woman", state: "active" });
  const people = [];
  for (const [name, hue] of [["Ravi", 20], ["Kiran", 150], ["Devendra", 260], ["Imran", 330]]) {
    const person = await createMember({ name, gender: "man", state: "active" });
    const path = `${person.id}/checked/${randomUUID()}.jpg`;
    await upload("photos", path, await picture(painter, hue));
    psql(`insert into public.photos (user_id, storage_path, position, moderation, width, height)
      values ('${person.id}', '${path}', 0, 'approved', 1080, 1350)`);
    people.push(person);
  }
  psql(`update public.profiles set private_photos = true where id = '${people[3].id}'`);
  await upload("event-assets", `${run}/cover.jpg`, await picture(painter, 200, { width: 1600, height: 900 }));
  psql(`update public.events set image_path = '${run}/cover.jpg' where id = '${run}'`);
  for (const person of people.slice(0, 2)) {
    psql(`insert into public.event_rsvps (event_id, user_id, status) values ('${full}', '${person.id}', 'going')`);
  }
  for (const person of [asha, ...people]) {
    psql(`insert into public.event_rsvps (event_id, user_id, status, checked_in_at)
      values ('${past}', '${person.id}', 'going', now() - interval '4 hours')`);
  }
  const host = await createHost(partner);
  const status = (id) =>
    psql(`select status from public.event_rsvps where event_id = '${id}' and user_id = '${asha.id}'`);

  // ---- The list and one event -----------------------------------------------
  page = await openApp(browser, app, asha, "/events");
  await see(page, /Sunday run and coffee/);
  await see(page, /You went to/);
  await shot(page, "01-list");
  await press(page, /Sunday run and coffee/);
  await see(page, "Reserve a place");
  await see(page, /pay at the venue/);
  await shot(page, "02-detail");

  await press(page, "Reserve a place");
  await see(page, "You're going. Your ticket is ready.");
  check("a place is reserved", status(run) === "going");
  await shot(page, "03-reserved");

  // ---- The ticket -----------------------------------------------------------
  const code = psql(`select ticket_code from public.event_rsvps
    where event_id = '${run}' and user_id = '${asha.id}'`);
  await press(page, "Show ticket");
  await see(page, "Show this at the door");
  await see(page, code);
  check("the ticket shows the server's code", true);
  await shot(page, "04-ticket");

  await page.context().route(api, (route) => route.abort("internetdisconnected"));
  await page.reload();
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, code);
  check("reopened with the server out of reach, the ticket is there", true);
  await shot(page, "05-ticket-offline");
  await page.context().unroute(api);
  await page.reload();
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, code);

  psql(`update public.events set starts_at = date_trunc('minute', now()) + interval '30 minutes',
          ends_at = date_trunc('minute', now()) + interval '3 hours' where id = '${run}'`);
  // The open ticket reads again when the door opens to it: a reload stands in.
  await page.reload();
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, code);
  await rpc(host, "partner_check_in", { event_id: run, ticket_code: code });
  await see(page, "You're checked in.", 40_000);
  check("the open ticket notices the host's check-in by itself", true);
  await shot(page, "06-ticket-checked-in");

  // ---- The waiting list -----------------------------------------------------
  await page.goto(`${app.url}/events/${full}`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await press(page, "Join the waitlist");
  await see(page, /You're on the waitlist\./);
  check("a full event puts the member on the waitlist", status(full) === "waitlisted");
  await shot(page, "07-waitlist");
  await press(page, "Leave the waitlist");
  await see(page, "You've left the waitlist.");
  check("and the waitlist can be left", status(full) === "cancelled");

  // ---- Giving a place up ----------------------------------------------------
  await page.goto(`${app.url}/events/${swap}`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await press(page, "Reserve a place");
  await see(page, "You're going. Your ticket is ready.");
  await page.mouse.move(195, 500);
  await page.mouse.wheel(0, 2000);
  await press(page, "Give up my place");
  await see(page, "Give up your place?");
  await shot(page, "08-give-up");
  await page.getByRole("button", { name: "Give up my place", exact: true }).last().click();
  await see(page, "You've given up your place.");
  check("a place is given up", status(swap) === "cancelled");

  // ---- Picks ----------------------------------------------------------------
  await page.goto(`${app.url}/events`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await press(page, /Pottery for beginners/);
  await see(page, "Who would you like to see again?");
  await see(page, "Ravi, 30");
  await shot(page, "09-picks");
  await face(page, /Pick Ravi/).click();
  await face(page, /Pick Devendra/).click();
  await press(page, "Send 2 picks");
  await see(page, /2 picks sent\./);
  check("picks reach the server",
    psql(`select count(*) from public.event_picks where event_id = '${past}' and picker_id = '${asha.id}'`) === "2");
  await shot(page, "10-picks-sent");

  // ---- Report or block from the picks ---------------------------------------
  await press(page, /Report or block Kiran/);
  await see(page, "Report Kiran");
  await shot(page, "11-report");
  await press(page, "Block without reporting");
  await see(page, "Block Kiran?");
  await press(page, "Block", { exact: true });
  await see(page, "You've blocked Kiran.");
  await press(page, "Done", { exact: true });
  await see(page, "Who would you like to see again?");
  await gone(page, "Kiran, 30");
  check("a person blocked from the picks leaves the grid",
    psql(`select count(*) from public.blocks where blocker_id = '${asha.id}'`) === "1");
  await shot(page, "12-picks-after-block");

  // ---- Cancelled ------------------------------------------------------------
  psql(`select public.cancel_event('${run}', 'Rained off.')`);
  await page.goto(`${app.url}/events/${run}`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, "This event was cancelled.");
  check("a cancelled event says so to who had a place", true);
  await shot(page, "13-cancelled");

  // ---- Other windows --------------------------------------------------------
  psql(`insert into public.event_rsvps (event_id, user_id, status) values ('${swap}', '${asha.id}', 'going')
    on conflict (event_id, user_id) do update set status = 'going'`);
  const problems = [...page.problems.filter((p) => !/internetdisconnected|ERR_INTERNET|Failed to load resource/.test(p))];
  const looks = [
    ["14-small-list", { viewport: { width: 320, height: 568 } }, "/events", /Board games evening/],
    ["15-small-detail", { viewport: { width: 320, height: 568 } }, `/events/${full}`, "Join the waitlist"],
    ["16-small-ticket", { viewport: { width: 320, height: 568 } }, `/events/${swap}/ticket`, "Show this at the door"],
    ["17-small-picks", { viewport: { width: 320, height: 568 } }, `/events/${past}/picks`, "Ravi, 30"],
    ["18-fold", { viewport: { width: 673, height: 841 } }, `/events/${full}`, "Join the waitlist"],
    ["19-landscape-ticket", { viewport: { width: 844, height: 390 } }, `/events/${swap}/ticket`, "Show this at the door"],
    ["20-dark-list", { colorScheme: "dark" }, "/events", /Board games evening/],
    ["21-dark-ticket", { colorScheme: "dark" }, `/events/${swap}/ticket`, "Show this at the door"],
    ["22-dark-picks", { colorScheme: "dark" }, `/events/${past}/picks`, "Ravi, 30"],
  ];
  for (const [name, options, path, words] of looks) {
    const other = await openApp(browser, app, asha, path, options);
    await see(other, words);
    await shot(other, name);
    await other.context().close();
  }
  check("no page errors", problems.length === 0, problems.join("\n"));
} catch (error) {
  if (page) {
    console.error(await screenText(page).catch(() => ""));
    console.error(page.problems.join("\n"));
    if (shots) await page.screenshot({ path: `${shots}/failure.png` }).catch(() => {});
  }
  throw error;
} finally {
  await browser.close();
  app.close();
}
finish();
