// The operations pages, through a browser: cafés and their times, a time cancelled
// under a booked date, a hand-picked introduction, held chat messages, a test run
// and the back office (office.mjs). Run with the local stack and the web app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
// The test run needs the engine (ENGINE_PYTHON, or services/engine/.venv).
import { spawn, spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";
import { functionEnv } from "../lib.mjs";
import {
  check,
  cleanUp,
  createStaff,
  env,
  finish,
  look,
  member,
  psql,
  signInWithLink,
  sleep,
  watchPolicy,
  web,
} from "./lib.mjs";
import { cleanOffice, office } from "./office.mjs";

const PHONES = ["919800000051", "919800000052", "919800000053", "919800000054"];
const CAFE = "E2E Chai Room";
const browser = await chromium.launch();

async function visitor(options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
  const page = await context.newPage();
  const blocked = options.javaScriptEnabled === false ? [] : await watchPolicy(page);
  return { context, page, blocked };
}

const MINE = `(select id from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")}))`;

/**
 * Removes the members, cafés and runs this check made, and leaves the staff
 * signed in; cafés go after the dates that used their times.
 */
function reset() {
  psql(`set storage.allow_delete_query = 'true';
        delete from public.moderation_queue where user_id in ${MINE};
        delete from public.introductions where a_id in ${MINE} or b_id in ${MINE};
        delete from public.match_runs where params ->> 'e2e' = 'ops';
        delete from storage.objects where bucket_id = 'venue-assets' and split_part(name, '/', 1) in (
          select id::text from public.venues where name like 'E2E %');
        delete from public.venue_slots where venue_id in (
          select id from public.venues where name like 'E2E %');
        delete from public.venues where name like 'E2E %';
        delete from public.ops_alerts where dedupe_key in ('slots_low:pnq', 'slots_none:pnq');
        delete from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")});`);
}

function clean() {
  reset();
  cleanOffice();
  cleanUp(PHONES);
}

const isoDay = (offset) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" }).format(
    new Date(Date.now() + offset * 86_400_000),
  );

/** A large picture, as a phone takes them: noise, so it stays large. */
const bigPicture = (page) =>
  page.evaluate(() => {
    const canvas = document.createElement("canvas");
    canvas.width = 2400;
    canvas.height = 1600;
    const draw = canvas.getContext("2d");
    const image = draw.createImageData(2400, 1600);
    for (let i = 0; i < image.data.length; i++) image.data[i] = i % 4 === 3 ? 255 : Math.random() * 256;
    draw.putImageData(image, 0, 0);
    return canvas.toDataURL("image/png").split(",")[1];
  });

const venueRow = (columns) =>
  psql(`select ${columns} from public.venues where name = '${CAFE}'`);

async function cafes(page) {
  await page.goto(`${web}/admin/venues`);
  await page.getByRole("link", { name: "Add a café" }).click();
  await page.waitForURL(/venues\/new$/);

  await page.getByLabel("Café name").fill(CAFE);
  await page.getByLabel("Area").selectOption({ label: "Koregaon Park" });
  await page.getByLabel("Street address").fill("North Main Road, Koregaon Park");
  await page.getByLabel(/Map position/).fill("next to the park");
  await page.getByLabel(/First-date menu/).fill("Two chais and a bun maska");
  await page.getByLabel("Contact email").fill("manager@e2e.test");
  await page.getByRole("button", { name: "Add café" }).click();
  const alert = page.getByRole("main").getByRole("alert");
  await alert.waitFor();
  check("a wrong map position is named", /Map position/.test(await alert.innerText()), await alert.innerText());
  check(
    "and what was typed stays",
    (await page.getByLabel("Café name").inputValue()) === CAFE &&
      (await page.getByLabel("Area").evaluate((s) => s.selectedOptions[0].label)) === "Koregaon Park",
    await page.getByLabel("Café name").inputValue(),
  );
  await look(page, "venue-new-error");

  await page.getByLabel(/Map position/).fill("18.5362, 73.8940");
  const picture = Buffer.from(await bigPicture(page), "base64");
  const field = page.getByLabel(/^Picture/);
  await field.setInputFiles({ name: "cafe.png", mimeType: "image/png", buffer: picture });
  await page.waitForFunction(
    () => document.querySelector('input[type="file"]').files[0]?.name === "picture.jpg",
  );
  const sent = await field.evaluate((input) => input.files[0].size);
  check("a large photo is made smaller before it is sent", sent < picture.length / 4, { sent, was: picture.length });
  await page.getByRole("button", { name: "Add café" }).click();
  await page.waitForURL(/notice=created/);
  const id = venueRow("id");
  check("the café is saved in its area's city", venueRow("city_code") === "pnq", venueRow("city_code"));
  check("with who hears of its bookings",
    psql(`select contact_email from public.venue_contacts where venue_id = '${id}'`) ===
      "manager@e2e.test");
  check(
    "with its map position and picture",
    venueRow("round(extensions.st_y(location::extensions.geometry)::numeric, 4)") === "18.5362" &&
      venueRow("photo_path like id::text || '/%.jpg'") === "t",
    venueRow("photo_path"),
  );
  const image = page.getByAltText(`Picture of ${CAFE}`);
  await image.scrollIntoViewIfNeeded();
  await page.waitForLoadState("networkidle");
  const width = await image.evaluate((img) => (img.complete ? img.naturalWidth : 0));
  check("the picture shows, at most 1600 wide", width === 1600, width);
  const low = await page.getByRole("main").getByRole("alert").allInnerTexts();
  check("a café without times warns that the city is short", /Pune has 0 free places/.test(low.join()), low);
  await look(page, "venue-created");

  // Weekly times: every day, two times, one week, two dates at once.
  for (const day of ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]) {
    await page.getByRole("checkbox", { name: day }).check();
  }
  await page.getByLabel("Time 1").fill("19:00");
  await page.getByLabel("Time 2").fill("11:00");
  await page.getByLabel("For how many weeks").selectOption("1");
  await page.getByRole("button", { name: "Add weekly times" }).click();
  await page.waitForURL(/notice=added/);
  const slots = () => Number(psql(`select count(*) from public.venue_slots where venue_id = '${id}'`));
  check("weekly times are added", slots() === 14, slots());
  const notice = await page.getByRole("status").first().innerText();
  // How many of them fall within seven days depends on the hour this runs.
  const free = psql(`select sum(capacity - booked) from public.venue_slots where venue_id = '${id}'
                     and starts_at > now() and starts_at < now() + interval '7 days'`);
  check("and counted", notice.includes("Added 14 times") && notice.includes(`${free} free places`), {
    notice,
    free,
  });
  check(
    "which clears the warning",
    (await page.getByRole("main").getByRole("alert").count()) === 0,
    await page.getByRole("main").getByRole("alert").allInnerTexts(),
  );

  await page.getByText("Add one time").click();
  const once = page.locator("details", { hasText: "Add one time" });
  await once.getByLabel("Date", { exact: true }).fill(isoDay(10));
  await once.getByLabel("Start time").fill("16:00");
  await once.getByRole("button", { name: "Add this time" }).click();
  await page.waitForURL(/created=1&/);
  check("one time is added", slots() === 15, slots());
  await look(page, "venue-times");
  return id;
}

/** A matched pair with a booked date on this café's first time after tomorrow. */
async function bookedDate(venueId) {
  const people = [];
  for (const [phone, name, gender] of [
    [PHONES[0], "Isha", "woman"],
    [PHONES[1], "Rohan", "man"],
  ]) {
    people.push(
      await member(
        phone,
        `first_name = '${name}', gender = '${gender}', city_code = 'pnq',
         birth_date = date '1995-05-05', onboarding_state = 'active'`,
      ),
    );
  }
  const [a, b] = people.sort();
  const slot = psql(`select id from public.venue_slots where venue_id = '${venueId}'
                     and starts_at > now() + interval '48 hours' order by starts_at limit 1`);
  psql(`with i as (
          insert into public.introductions
            (city_code, a_id, b_id, source, status, sent_at, mutual_at)
          values ('pnq', '${a}', '${b}', 'manual', 'mutual', now(), now()) returning id)
        insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by, slot_id, status, confirmed_at)
        select id, array['${slot}']::uuid[], now(), now() + interval '72 hours', '${slot}', 'booked', now() from i;
        update public.venue_slots set booked = 1 where id = '${slot}';`);
  return slot;
}

async function cancel(page, venueId) {
  const slot = await bookedDate(venueId);
  await page.goto(`${web}/admin/venues/${venueId}`);
  await page.locator(`a[href*="slot=${slot}"]`).click();
  await page.waitForURL(/slot=/);
  const chosen = page.getByRole("region", { name: /,/ });
  const words = await chosen.innerText();
  check(
    "before cancelling, it says what happens to the date on it",
    /1 of 2 places taken/.test(words) && /1 date is on this time/.test(words) && /refunded in full/.test(words),
    words,
  );
  await look(page, "venue-cancel");
  await chosen.getByLabel(/Why it is cancelled/).fill("The café is closed for repairs");
  await chosen.getByRole("button", { name: "Cancel this time" }).click();
  await page.waitForURL(/notice=cancelled/);
  const notice = await page.getByRole("status").first().innerText();
  check("and reports the date it moved", /1 date went back/.test(notice), notice);
  const state = psql(`select (s.cancelled_at is not null) || ',' || s.booked || ',' || d.status || ',' || (d.slot_id is null)
                      from public.venue_slots s, public.dates d
                      where s.id = '${slot}' and d.intro_id in (select id from public.introductions where a_id in ${MINE})`);
  check("the time is cancelled and the date is choosing again", state === "true,0,pending_slot,true", state);

  await page.goto(`${web}/admin/venues/${venueId}?slot=${slot}#time`);
  const after = await page.getByRole("region", { name: /,/ }).innerText();
  check(
    "and afterwards says why it was cancelled and whose date was on it",
    after.includes("The café is closed for repairs") && /by staff/.test(after) &&
      after.includes("had booked, moved off; now picking another time") && !/· booked/.test(after),
    after,
  );

  // Closing a café is a tick box on the same page.
  await page.getByLabel("Open for dates").uncheck();
  await page.getByRole("button", { name: "Save changes" }).click();
  await page.waitForURL(/notice=saved/);
  check("a café can be closed", venueRow("is_active") === "f", venueRow("is_active"));
  await page.getByLabel("Remove this picture").check();
  await page.getByRole("button", { name: "Save changes" }).click();
  await page.getByAltText(`Picture of ${CAFE}`).waitFor({ state: "detached" });
  const left = psql(`select count(*) from storage.objects
                     where bucket_id = 'venue-assets' and split_part(name, '/', 1) = '${venueId}'`);
  check("and its picture removed", venueRow("photo_path is null") === "t" && left === "0", left);

  await page.goto(`${web}/admin/venues`);
  await look(page, "venues-list");
}

/** Without scripts the forms still post and answer. */
async function withoutScripts(cookies, venueId) {
  const { context, page } = await visitor({ javaScriptEnabled: false });
  await context.addCookies(cookies);
  await page.goto(`${web}/admin/venues/${venueId}`);
  await page.getByText("Add one time").click();
  const once = page.locator("details", { hasText: "Add one time" });
  await once.getByLabel("Date", { exact: true }).fill(isoDay(11));
  await once.getByLabel("Start time").fill("10:30");
  await once.getByRole("button", { name: "Add this time" }).click();
  await page.waitForURL(/notice=added/);
  check("without scripts, a time can still be added", /Added 1 time/.test(await page.getByRole("status").first().innerText()), page.url());
  await context.close();
}

/** A run with two pairs, made directly; returns ids by name. */
async function twoPairs() {
  const people = {};
  for (const [phone, name, gender] of [
    [PHONES[0], "Anika", "woman"],
    [PHONES[1], "Bharat", "man"],
    [PHONES[2], "Chitra", "woman"],
    [PHONES[3], "Dev", "man"],
  ]) {
    people[name] = await member(
      phone,
      `first_name = '${name}', gender = '${gender}', city_code = 'pnq',
       interested_in = array['${gender === "woman" ? "man" : "woman"}']::public.gender[],
       birth_date = date '1995-05-05', onboarding_state = 'active'`,
    );
  }
  const run = randomUUID();
  const pair = (x, y) => [people[x], people[y]].sort();
  psql(`insert into public.match_runs (id, city_code, kind, week_start, params, status, pool_size, pairs_proposed)
        values ('${run}', 'pnq', 'manual', (now() at time zone 'Asia/Kolkata')::date, '{"e2e":"ops"}', 'proposed', 4, 2);
        insert into public.introductions (run_id, city_code, a_id, b_id, final_score, note_for_a, note_for_b) values
          ('${run}', 'pnq', '${pair("Anika", "Bharat")[0]}', '${pair("Anika", "Bharat")[1]}', 0.81, 'n', 'n'),
          ('${run}', 'pnq', '${pair("Chitra", "Dev")[0]}', '${pair("Chitra", "Dev")[1]}', 0.77, 'n', 'n');
        insert into public.pair_scores (run_id, a_id, b_id, score_ab, score_ba, mutual, final, parts)
        values ('${run}', '${pair("Anika", "Dev")[0]}', '${pair("Anika", "Dev")[1]}', 0.7, 0.7, 0.7, 0.7, '{}');`);
  return people;
}

async function handPick(page) {
  reset();
  const people = await twoPairs();
  // A long one-word name must wrap, not push the page sideways.
  psql(`update public.profiles set first_name = 'Venkatanarasimharajuvaripeta' where id = '${people.Dev}'`);
  await page.goto(`${web}/admin/matches?city=pnq`);
  await look(page, "matches-long-name");
  psql(`update public.profiles set first_name = 'Dev' where id = '${people.Dev}'`);
  await page.goto(`${web}/admin/matches?city=pnq`);
  await page.getByRole("link", { name: "Introduce by hand" }).click();
  await page.waitForURL(/introduce/);
  await page.getByRole("link", { name: /^Anika/ }).click();
  await page.waitForURL(/a=/);
  const second = page.getByRole("region", { name: "Who should meet Anika?" });
  const listed = await second.innerText();
  check("each with who they want to meet", /wants women/.test(listed), listed);
  const chosen = await second.locator("p").first().innerText();
  check("and the first person's own wishes are said, not a gap", /wants /.test(chosen) && !/·\s*·/.test(chosen), chosen);
  check(
    "someone who couldn't meet them is not offered",
    (await second.getByRole("link", { name: /^Chitra/ }).count()) === 0 &&
      /aren't looking to meet each other/.test(listed),
    listed,
  );
  check(
    "the second person is chosen from those not already paired with the first",
    /Dev[^]*score 0\.7/.test(listed) && /Chitra/.test(listed) && !/Bharat/.test(listed),
    listed,
  );
  await look(page, "introduce-second");
  await second.getByRole("link", { name: /^Dev/ }).click();
  await page.waitForURL(/b=/);
  await page.getByLabel("Note Anika will see").fill("Call Dev on 98765 43210");
  await page.getByLabel("Note Dev will see").fill("You both like long walks.");
  await page.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Send introduction" }).click();
  const alert = page.getByRole("main").getByRole("alert");
  await alert.waitFor();
  check("a note with a number is refused", /contact details/.test(await alert.innerText()), await alert.innerText());
  check(
    "and both notes stay",
    (await page.getByLabel("Note Dev will see").inputValue()) === "You both like long walks.",
    await page.getByLabel("Note Dev will see").inputValue(),
  );
  await look(page, "introduce-review");
  await page.getByLabel("Note Anika will see").fill("You both cook on Sundays.");
  await page.getByRole("button", { name: "Send introduction" }).click();
  await page.waitForURL(/notice=introduced/);
  const [a, b] = [people.Anika, people.Dev].sort();
  const intro = psql(`select source || ',' || status from public.introductions where a_id = '${a}' and b_id = '${b}'`);
  check("the introduction is made and sent at once", intro === "manual,sent", intro);

  // The database's own rules are shown in its words, before anything is written.
  await page.goto(`${web}/admin/matches/introduce?city=pnq&a=${people.Anika}&b=${people.Chitra}`);
  const why = await page.getByRole("main").getByRole("alert").innerText();
  check("a pair that breaks a rule says which", /aren't looking to meet each other/.test(why), why);
  check(
    "and offers no notes to write",
    (await page.getByRole("button", { name: "Send introduction" }).count()) === 0,
    page.url(),
  );
  const compared = await page.getByRole("main").innerText();
  check("with who each of them wants to meet", /wants men/.test(compared), compared);
  await page.goto(`${web}/admin/matches/introduce?city=pnq`);
  await page.getByLabel("Find any member by first name").fill("Chit");
  await page.getByRole("button", { name: "Find" }).click();
  await page.waitForURL(/q=Chit/);
  const found = page.getByRole("list", { name: "Found by name" });
  check(
    "a reviewer finds anyone in the city by first name, without their number",
    (await found.getByRole("link", { name: /^Chitra/ }).count()) === 1 &&
      !/\d{10}/.test(await found.innerText()),
    page.url(),
  );
  return people;
}

/** An owner can pick anyone by first name, whether or not a run has listed them. */
async function byName(page, people) {
  await page.goto(`${web}/admin/matches/introduce?city=pnq`);
  const search = () => page.getByLabel("Find any member by first name");
  const results = page.getByRole("list", { name: "Found by name" });
  await search().fill("Chit");
  await page.getByRole("button", { name: "Find" }).click();
  await page.waitForURL(/q=Chit/);
  await results.getByRole("link", { name: /^Chitra/ }).click();
  await page.waitForURL(/a=/);
  await search().fill("Bhar");
  await page.getByRole("button", { name: "Find" }).click();
  await page.waitForURL(/q=Bhar/);
  await look(page, "introduce-search");
  await results.getByRole("link", { name: /^Bharat/ }).click();
  await page.waitForURL(/b=/);
  await page.getByLabel("Note Chitra will see").fill("You both cycle to work.");
  await page.getByLabel("Note Bharat will see").fill("You both cycle to work.");
  await page.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Send introduction" }).click();
  await page.waitForURL(/notice=introduced/);
  const [a, b] = [people.Chitra, people.Bharat].sort();
  const intro = psql(`select source || ',' || status from public.introductions where a_id = '${a}' and b_id = '${b}'`);
  check("an owner introduces two members found by name", intro === "manual,sent", intro);
}

/** A booked date's chat with two held messages and one the model flagged. */
async function heldMessages() {
  reset();
  const people = [];
  for (const [phone, name, gender] of [
    [PHONES[0], "Farah", "woman"],
    [PHONES[1], "Gautam", "man"],
  ]) {
    people.push(
      await member(
        phone,
        `first_name = '${name}', gender = '${gender}', city_code = 'pnq',
         birth_date = date '1995-05-05', onboarding_state = 'active'`,
      ),
    );
  }
  const [farah, gautam] = people;
  const [a, b] = [...people].sort();
  const ids = { one: randomUUID(), two: randomUUID(), seen: randomUUID() };
  psql(`with i as (
          insert into public.introductions (city_code, a_id, b_id, source, status, sent_at, mutual_at)
          values ('pnq', '${a}', '${b}', 'manual', 'mutual', now(), now()) returning id),
        d as (
          insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by, status, confirmed_at)
          select id, '{}', now(), now(), 'booked', now() from i returning id)
        insert into public.conversations (date_id, a_id, b_id)
        select id, '${a}', '${b}' from d on conflict (date_id) do nothing;
        create temp table c as select id from public.conversations where a_id = '${a}' and b_id = '${b}';
        insert into public.messages (id, conversation_id, sender_id, body, held, flagged, created_at)
        select v.id::uuid, c.id, v.sender::uuid, v.body, v.held, v.flagged, now() - v.ago::interval
        from c, (values
          ('${randomUUID()}', '${farah}', 'Looking forward to Saturday.', false, false, '30 minutes'),
          ('${ids.one}', '${gautam}', 'Send me 2000 on gautam@okbank today.', true, true, '20 minutes'),
          ('${ids.two}', '${gautam}', 'UPI me the booking money at gautam@okbank.', true, true, '10 minutes'),
          ('${ids.seen}', '${farah}', 'My cousin can pay you back.', false, true, '5 minutes')
        ) as v(id, sender, body, held, flagged, ago);
        insert into public.moderation_queue (item_type, item_id, user_id, reason, created_at) values
          ('message', '${ids.one}', '${gautam}', 'chat_hold', now() - interval '3 minutes'),
          ('message', '${ids.two}', '${gautam}', 'chat_hold', now() - interval '2 minutes'),
          ('message', '${ids.seen}', '${farah}', 'ai_screen', now() - interval '1 minute');`);
  return ids;
}

async function moderation(page) {
  const ids = await heldMessages();
  await page.goto(`${web}/admin/edits`);
  const card = (words) =>
    page.getByRole("article").filter({ has: page.locator("p.font-serif", { hasText: words }) });
  const first = card("Send me 2000");
  const words = await first.innerText();
  check(
    "a held message is shown with what was said before it",
    /Gautam, \d+ · Chat message/.test(words) && /to Farah/.test(words) && /Farah · /.test(words) &&
      /Looking forward to Saturday/.test(words) && /Not delivered yet/.test(words),
    words,
  );
  const flagged = await card("My cousin").innerText();
  check("a flagged one says it was delivered", /Already delivered/.test(flagged) && /not delivered/.test(flagged), flagged);
  await look(page, "edits-messages");

  const held = (id) => psql(`select held from public.messages where id = '${id}'`);
  await first.getByRole("button", { name: "Approve" }).click();
  await first.waitFor({ state: "detached" });
  check("approving a held message delivers it", held(ids.one) === "f", held(ids.one));
  const other = card("UPI me the booking money");
  await other.getByRole("button", { name: "Reject" }).click();
  await other.getByRole("alert").waitFor();
  check("rejecting needs a reason, said on the item itself", held(ids.two) === "t", held(ids.two));
  await other.getByLabel(/Reason/).fill("Asking for money");
  await other.getByRole("button", { name: "Reject" }).click();
  await other.waitFor({ state: "detached" });
  const decided = psql(`select status from public.moderation_queue where item_id = '${ids.two}'`);
  check("rejecting keeps it hidden", held(ids.two) === "t" && decided === "rejected", decided);
  const cousin = card("My cousin");
  await cousin.getByText("Send to safety", { exact: true }).click();
  await cousin.getByLabel("What worries you").selectOption("scam");
  await cousin.getByLabel("What you saw").fill("Asking for money");
  await cousin.getByRole("button", { name: "Send to the safety team" }).click();
  await page.waitForURL(/sent=1/);
  await card("My cousin").waitFor({ state: "detached" });
  const reported = psql(`select r.context_type || ' ' || r.priority from public.reports r
    join public.messages m on m.conversation_id = r.context_id
    where m.id = '${ids.seen}' and r.reporter_id is null`);
  check("a worrying message goes to the safety team", reported === "chat p1", reported);
  check("and a delivered one is taken out of the chat", held(ids.seen) === "t", held(ids.seen));
}

// The engine for the test run: the same one the matching check starts.
const engineDir = fileURLToPath(new URL("../../../services/engine", import.meta.url));
const venv = `${engineDir}/.venv/bin/python`;
const python = process.env.ENGINE_PYTHON ?? (existsSync(venv) ? venv : "python3");

async function testRun(page) {
  const secrets = functionEnv();
  const usable =
    spawnSync(python, ["-c", "import mila_engine, uvicorn"], { cwd: engineDir }).status === 0;
  if (!usable || !secrets.ENGINE_URL) {
    console.log("skip test run: no engine here");
    return;
  }
  const password = randomUUID();
  psql(`alter role mila_engine password '${password}'`);
  const url = Object.assign(new URL(env.DB_URL), { username: "mila_engine", password }).href;
  const port = new URL(secrets.ENGINE_URL).port || "8100";
  const server = spawn(
    python,
    ["-m", "uvicorn", "mila_engine.api:create_app", "--factory", "--host", "0.0.0.0", "--port", port],
    {
      cwd: engineDir,
      env: { ...process.env, DATABASE_URL: url, ENGINE_SECRET: secrets.ENGINE_SECRET, ANTHROPIC_API_KEY: "" },
      stdio: ["ignore", "inherit", "inherit"],
    },
  );
  try {
    for (let i = 0; i < 60; i++) {
      if (await fetch(`http://127.0.0.1:${port}/health`).then((r) => r.ok, () => false)) break;
      await sleep(500);
    }
    const since = psql("select now()");
    const runs = () =>
      psql(`select count(*) from public.match_runs where city_code = 'pnq' and kind = 'manual'
            and params ->> 'test' = 'true' and started_at > '${since}'`);
    await page.goto(`${web}/admin/matches?city=pnq`);
    await page.getByRole("button", { name: "Test run" }).click();
    await page.waitForURL(/notice=started|error=/);
    check("a test run starts", /notice=started/.test(page.url()), page.url());
    for (let i = 0; i < 40 && runs() === "0"; i++) await sleep(500);
    check("the engine records it as a test run", runs() === "1", runs());
    await page.goto(`${web}/admin/matches?city=pnq`);
    const main = await page.getByRole("main").innerText();
    check("and it is labelled", /test run: test members only/.test(main), main.slice(0, 200));
    psql(`delete from public.match_runs where city_code = 'pnq' and started_at > '${since}'`);
  } finally {
    server.kill();
  }
}

const before = psql("select is_open || ',' || weekly_matching_open from public.cities where code = 'pnq'").split(",");

try {
  clean();
  await createStaff("ops@e2e.test", "owner");
  await createStaff("matcher@e2e.test", "reviewer");

  const owner = await visitor();
  await signInWithLink(owner.page, "ops@e2e.test");
  const venueId = await cafes(owner.page);
  await cancel(owner.page, venueId);
  await withoutScripts(await owner.context.cookies(), venueId);

  const reviewer = await visitor();
  await signInWithLink(reviewer.page, "matcher@e2e.test");
  await reviewer.page.goto(`${web}/admin/venues`);
  check("cafés are the owner's", new URL(reviewer.page.url()).searchParams.has("denied"), reviewer.page.url());
  // A run's scores list only members a run could still pair.
  psql("update public.cities set weekly_matching_open = true where code = 'pnq'");
  await byName(owner.page, await handPick(reviewer.page));
  await moderation(reviewer.page);
  await testRun(reviewer.page);
  await office(owner.page);
  check("owner pages: nothing blocked by the script policy", owner.blocked.length === 0, owner.blocked);
  check("review pages: nothing blocked by the script policy", reviewer.blocked.length === 0, reviewer.blocked);
  await owner.context.close();
  await reviewer.context.close();
} finally {
  await browser.close();
  clean();
  psql(`update public.cities set is_open = ${before[0]}, weekly_matching_open = ${before[1]} where code = 'pnq'`);
}
finish();
