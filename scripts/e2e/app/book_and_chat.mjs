// Two members book a café date and message each other in the web build of the
// app, against a local stack.
//
//   supabase start, then in apps/mobile:
//     flutter build web --release --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/book_and_chat.mjs
//
// SHOTS=<folder> keeps a picture of every step. WEB_DIR points at another build.
import { randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright";
import { check, finish, until } from "../lib.mjs";
import {
  call,
  createMember,
  createReviewer,
  openApp,
  picture,
  press,
  psql,
  rpc,
  said,
  screenText,
  see,
  serveApp,
  sleep,
  typeInto,
} from "./support.mjs";

const shots = process.env.SHOTS;
if (shots) mkdirSync(shots, { recursive: true });

/** Waits for transitions and pictures to settle, then keeps the screen. */
async function shot(page, name) {
  await page.waitForLoadState("networkidle");
  await sleep(900);
  if (shots) await page.screenshot({ path: `${shots}/${name}.png` });
}

async function expectText(page, name, value, seconds = 20) {
  const ok = await see(page, value, seconds * 1000).then(() => true, () => false);
  check(name, ok, ok ? "" : await screenText(page));
}

async function write(page, message) {
  const field = page.locator("textarea, input[type=text]").last();
  await typeInto(field, message, 8);
}

let app;
let browser;
let page;
const errors = [];

/** A member's own browser, already signed in. */
async function device(member, path, options = {}) {
  const opened = await openApp(browser, app, member, path, {
    locale: "en-IN",
    timezoneId: "Asia/Kolkata",
    ...options,
  });
  opened.on("pageerror", (error) => errors.push(`${member.name}: ${error.message}`));
  page = opened;
  return opened;
}

async function open(target, path) {
  page = target;
  await target.goto(`${app.url}${path}`);
  await target.locator("flt-semantics").first().waitFor({ state: "attached", timeout: 30_000 });
}

async function staff(role) {
  const user = await createReviewer();
  if (role !== "reviewer") {
    psql(`update public.staff_roles set role = '${role}' where user_id = '${user.id}'`);
  }
  return user;
}

const made = [];
let venue = null;
let photo = null;
const city = psql("select is_open || ',' || weekly_matching_open from public.cities where code = 'blr'");

function cleanUp() {
  const ids = made.map((id) => `'${id}'`).join(",");
  if (ids) {
    psql(`set storage.allow_delete_query = 'true';
          delete from storage.objects where bucket_id = 'venue-assets' and name = '${photo}';
          delete from public.moderation_queue where user_id in (${ids});
          delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
          delete from public.venues where id = ${venue ? `'${venue}'` : "null"};
          delete from auth.users where id in (${ids});`);
  }
  const [open_, matching] = city.split(",");
  psql(`update public.cities set is_open = ${open_}, weekly_matching_open = ${matching} where code = 'blr'`);
}

try {
  app = await serveApp();
  browser = await chromium.launch();

  // ------------------------------------------- the café, and a mutual yes
  const owner = await staff("owner");
  const reviewer = await staff("reviewer");
  made.push(owner.id, reviewer.id);
  const asha = await createMember({ name: "Asha", gender: "woman", state: "active" });
  const ravi = await createMember({ name: "Ravi", gender: "man", state: "active" });
  made.push(asha.id, ravi.id);
  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  psql(`update public.profiles set area_id = '${area}' where id in ('${asha.id}', '${ravi.id}')`);
  venue = (
    await rpc(owner, "admin_venue_save", {
      venue: {
        name: "Filter House",
        address: "12 80 Feet Road",
        city_code: "blr",
        area_id: area,
        lat: 12.9719,
        lng: 77.6412,
        first_date_menu: "Two coffees and a slice",
      },
    })
  ).id;
  // Test members are only offered test cafés.
  psql(`update public.venues set is_test = true where id = '${venue}'`);
  // A made-up stand-in for the café's photograph.
  const studio = await browser.newPage();
  const jpeg = await picture(studio, 28, { width: 1200, height: 900 });
  await studio.close();
  photo = `${venue}/${randomUUID()}.jpg`;
  const sent = await call(`/storage/v1/object/venue-assets/${photo}`, {
    token: owner.session.access_token,
    raw: jpeg,
    headers: { "content-type": "image/jpeg" },
  });
  if (sent.status !== 200) throw new Error(JSON.stringify(sent.body));
  await rpc(owner, "admin_venue_save", { venue: { id: venue, photo_path: photo } });
  await rpc(owner, "admin_venue_slots_bulk", {
    venue_id: venue,
    weekdays: [1, 2, 3, 4, 5, 6, 7],
    times: ["11:00", "19:00"],
    from_date: psql("select (now() at time zone 'Asia/Kolkata')::date + 2"),
    weeks: 1,
    capacity: 2,
  });

  const intro = (
    await rpc(reviewer, "admin_create_intro", {
      a_id: asha.id,
      b_id: ravi.id,
      note_for_a: "You both like long walks.",
      note_for_b: "You both cook on Sundays.",
    })
  ).intro_id;
  await rpc(ravi, "respond_to_intro", { intro_id: intro, kind: "yes" });
  const dateId = (await rpc(asha, "respond_to_intro", { intro_id: intro, kind: "yes" })).date_id;
  check("two members say yes", Boolean(dateId), dateId);
  const state = () =>
    psql(`select status || ' ' || coalesce(slot_id::text, '-') from public.dates
          where id = '${dateId}'`);

  // ----------------------------------------------------------- she picks
  const hers = await device(asha, "/dates");
  await expectText(hers, "her dates list asks for a time", /Pick a time/);
  await shot(hers, "01-dates-to-choose");
  await open(hers, `/dates/book/${intro}`);
  await expectText(hers, "the mutual yes opens booking", /It's mutual/);
  await expectText(hers, "with the travel", /min for you/);
  await expectText(hers, "and no word of money", /partner cafés/);
  const words = await screenText(hers);
  check("nothing about money anywhere", !/₹|date pass|refund/i.test(words), words);
  await shot(hers, "02-booking-choose");
  await press(hers, "Choose this time");
  await expectText(hers, "she is waiting for him", /asked Ravi to confirm/);
  check("a time is held", state().startsWith("pending_slot ") && !state().endsWith("-"), state());
  await shot(hers, "03-booking-waiting");

  // --------------------------------------------------------- he confirms
  const his = await device(ravi, "/dates");
  await expectText(his, "his list says she picked", /Asha picked a time/);
  await said(his, /Asha picked a time/).click();
  await expectText(his, "he is asked to confirm", /Confirm this time/);
  await shot(his, "04-booking-confirm");
  await press(his, "Confirm this time");
  await expectText(his, "his date is booked", /You're booked/);
  check("booked on the server", state().startsWith("booked "), state());
  await shot(his, "05-date-booked");
  await press(his, "See the date");
  await expectText(his, "the booked date opens from there", /Coffee with Asha/);
  await expectText(hers, "her screen follows without a reload", /You're booked/, 30);
  await shot(hers, "06-booked-live");

  // ------------------------------------------------------------ they talk
  await press(hers, "Open chat");
  await expectText(hers, "her chat opens", /Say hello to Ravi/);
  await press(his, "Message");
  await expectText(his, "his chat opens", /Say hello to Asha/);
  await write(hers, "See you at the café on the day.");
  await hers.keyboard.press("Enter");
  await expectText(hers, "her message is in her chat", /See you at the café on the day\./);
  await expectText(his, "it reaches him live", /See you at the café on the day\./);
  await write(his, "Looking forward to it. I'll get there early.");
  await press(his, "Send");
  await expectText(hers, "his answer reaches her live", /get there early/);

  // Sent by the button, then again without touching the field, several times:
  // the words have to reach the server every time.
  for (const round of [1, 2, 3]) {
    const bodies = [`By the button, ${round}.`, `Straight after, ${round}.`];
    await write(his, bodies[0]);
    await press(his, "Send");
    await sleep(500);
    await his.keyboard.type(bodies[1], { delay: 8 });
    await press(his, "Send");
    const stored = () =>
      psql(`select count(*) from public.messages where body in ('${bodies.join("', '")}')`);
    check(`sent by the button twice, round ${round}`, await until(() => stored() === "2", 20), stored());
  }

  // Offline: kept, then sent once.
  await hers.context().setOffline(true);
  await write(hers, "Lost signal in the metro.");
  await hers.keyboard.press("Enter");
  await expectText(hers, "offline, the message waits", /Waiting for a connection/);
  await shot(hers, "07-chat-offline");
  await hers.context().setOffline(false);
  await expectText(his, "back online, it arrives", /Lost signal in the metro/, 40);
  const count = () =>
    psql(`select count(*) from public.messages where body = 'Lost signal in the metro.'`);
  check("exactly once", (await until(() => count() !== "0" && count(), 20)) === "1", count());

  // Money talk is flagged to the one who receives it.
  await write(his, "Can you send me 500 rupees on my UPI today?");
  await his.keyboard.press("Enter");
  await expectText(hers, "she is warned about a money request", /Never send money or codes/);
  const mine = await screenText(his);
  check("he sees nothing different", !/Never send money or codes/.test(mine), mine);
  await shot(hers, "08-chat-hers");
  await shot(his, "09-chat-his");
  check("no delivery or holding words", !/\b(delivered|held|seen)\b/i.test(mine), mine);

  await press(hers, "Safety");
  await expectText(hers, "the safety sheet offers report", /Report or block Ravi/);
  await shot(hers, "10-chat-safety");

  // ------------------------------------------------- the date, and leaving it
  await open(hers, `/dates/${dateId}`);
  await expectText(hers, "the date shows the café", /12 80 Feet Road/);
  await shot(hers, "11-date-detail");
  await open(hers, `/dates/${dateId}/cancel`);
  await expectText(hers, "cancelling explains first", /tell Ravi you can't make it/);
  await shot(hers, "12-cancel-sheet");
  await press(hers, "Keep it");
  await open(hers, "/dates");
  await expectText(hers, "the list leads with the date", /Coffee with Ravi/);
  await shot(hers, "13-dates-booked");

  // ------------------------------------------- dark, a small phone and a desktop
  const dark = await device(asha, "/dates", { colorScheme: "dark" });
  await expectText(dark, "dark: the list", /Coffee with Ravi/);
  await shot(dark, "14-dark-dates");
  await open(dark, `/dates/${dateId}`);
  await shot(dark, "15-dark-date");
  await open(dark, `/dates/${dateId}/chat`);
  await expectText(dark, "dark: the chat", /get there early/);
  await shot(dark, "16-dark-chat");

  const small = await device(asha, `/dates/${dateId}/chat`, { viewport: { width: 320, height: 568 } });
  await expectText(small, "small phone: the chat", /get there early/);
  await shot(small, "17-small-chat");
  await open(small, `/dates/${dateId}`);
  await shot(small, "18-small-date");

  const wide = await device(asha, `/dates/${dateId}`, { viewport: { width: 1280, height: 800 } });
  await expectText(wide, "desktop: list and date together", /12 80 Feet Road/);
  check("desktop: no back button beside the list",
    (await wide.getByRole("button", { name: "Back", exact: true }).count()) === 0);
  await shot(wide, "19-wide-date");

  // ------------------------------------------------------------- cancel it
  await open(hers, `/dates/${dateId}/cancel`);
  await press(hers, "Cancel date");
  await expectText(hers, "she cancels", /You cancelled this date/);
  check("cancelled on the server", state().startsWith("cancelled "), state());
  await shot(hers, "20-date-cancelled");
  await open(his, `/dates/${dateId}`);
  await expectText(his, "he is told", /Asha cancelled this date/);

  check("no script errors", errors.length === 0, errors);
} catch (error) {
  check("the run finished", false, String(error));
  if (page) {
    console.error(`at ${page.url()}\n${await screenText(page)}\n${page.problems.join("\n")}`);
    if (shots) await page.screenshot({ path: `${shots}/failed.png` });
  }
} finally {
  await browser?.close();
  app?.close();
  cleanUp();
}
finish();
