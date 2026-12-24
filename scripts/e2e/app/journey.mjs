// One person's whole time with the app, in one browser, against the real
// server: an invite code, sign-up and consent, the identity check passed by
// staff, the interview, a profile and its review, an introduction, a date
// booked, the chat, the day itself, feedback, an event and its ticket, and
// deleting the account. Staff, the other member and the event's host act
// through the same calls their own screens make. The only thing written to the
// database by hand is the clock: a café time or an event is moved to now.
//
//   supabase start, then in apps/mobile:
//     flutter build web --release --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/journey.mjs      # from the repository root
//
// SHOTS=<folder> keeps screenshots. WEB_DIR points at another build.
// FAKES_PORT moves the SMS stand-in, as supabase/functions/.env then must too.
import { randomInt, randomUUID } from "node:crypto";
import { chromium } from "playwright";
import {
  check, finish, photo, received, staffUser, startFakes, until,
} from "../lib.mjs";
import { App } from "./driver.mjs";
import { answerInterview, consent, signIn, takeSelfie } from "./steps.mjs";
import { call, createMember, env, picture, psql, said, serveApp } from "./support.mjs";

const shots = process.env.SHOTS;
const one = (sql) => psql(sql).split("\n")[0];

/** A database function, as whoever holds [token]. */
async function rpc(token, name, body = {}) {
  const answer = await call(`/rest/v1/rpc/${name}`, { token, body });
  if (answer.status >= 300) throw new Error(`${name}: ${JSON.stringify(answer.body)}`);
  return answer.body;
}

/** A host's login, the way it is really made: an invitation and its link. */
async function inviteHost(owner, partnerId) {
  const email = `host-${randomInt(1e9)}@e2e.test`;
  const invited = await call("/functions/v1/admin-invite-user", {
    token: owner.token,
    body: { email, kind: "partner", partner_id: partnerId },
  });
  const mail = (await received("email")).findLast((m) => m.to.includes(email));
  const link = invited.body?.link ?? mail?.text.match(/http\S+token_hash=\S+/)?.[0];
  const opened = await call("/functions/v1/auth-verify", {
    body: { type: "magiclink", token_hash: link && new URL(link).searchParams.get("token_hash") },
  });
  if (!opened.body?.access_token) {
    throw new Error(`no host sign-in: ${JSON.stringify([invited.body, opened.body])}`);
  }
  return { id: opened.body.user.id, token: opened.body.access_token };
}

/** The other person, made ready: an active member with pictures and prompts. */
async function counterpart(browser) {
  const ravi = await createMember({ name: "Ravi", gender: "man", state: "active", prefix: "9198" });
  const painter = await browser.newPage();
  for (let position = 0; position < 3; position++) {
    const id = randomUUID();
    const path = `${ravi.id}/checked/${id}.jpg`;
    const sent = await call(`/storage/v1/object/photos/${path}`, {
      raw: await picture(painter, 210 + position * 60),
      headers: { "content-type": "image/jpeg", apikey: env.SECRET_KEY, authorization: `Bearer ${env.SECRET_KEY}` },
    });
    if (sent.status !== 200) throw new Error(JSON.stringify(sent.body));
    psql(`insert into public.photos (id, user_id, storage_path, position, width, height, has_face, moderation)
          values ('${id}', '${ravi.id}', '${path}', ${position}, 1080, 1350, true, 'approved')`);
  }
  psql(`insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
        select '${ravi.id}', id, 'Sunday sambar, cooked slowly and shared widely.',
          row_number() over (order by sort, id) - 1, 'approved'
        from public.prompts where is_active order by sort, id limit 3`);
  await painter.close();
  return { ...ravi, token: ravi.session.access_token };
}

const cityBefore = psql("select is_open || ',' || weekly_matching_open from public.cities where code = 'blr'");
const modeBefore = psql("select value from public.app_config where key = 'verification_mode'");
const siteBefore = psql("select value from public.app_config where key = 'site_url'");
let server;
let browser;
let app;
let venue;
try {
  await startFakes();
  server = await serveApp();
  browser = await chromium.launch({
    args: ["--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream"],
  });
  psql(`update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';
        update public.app_config set value = '"manual"' where key = 'verification_mode';
        update public.app_config set value = '"https://mila.example"' where key = 'site_url';
        delete from public.sms_sends`);

  // ---- What has to exist before she arrives ----------------------------------
  const owner = await staffUser(call, env, "owner");
  const reviewer = await staffUser(call, env, "reviewer");
  const safety = await staffUser(call, env, "safety");
  const area = one("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  venue = (await rpc(owner.token, "admin_venue_save", {
    venue: {
      name: "Filter House",
      address: "12 80 Feet Road",
      city_code: "blr",
      area_id: area,
      lat: 12.9719,
      lng: 77.6412,
    },
  })).id;
  await rpc(owner.token, "admin_venue_slots_bulk", {
    venue_id: venue,
    weekdays: [1, 2, 3, 4, 5, 6, 7],
    times: ["11:00", "19:00"],
    from_date: one("select (now() at time zone 'Asia/Kolkata')::date + 2"),
    weeks: 1,
    capacity: 2,
  });
  const partner = (await rpc(owner.token, "admin_partner_save", {
    partner: { name: "Lake Run Club", kind: "run_club", city_code: "blr", contact_email: "host@e2e.test" },
  })).id;
  await rpc(owner.token, "admin_partner_vet", {
    partner_id: partner,
    checklist: { video_call: true, two_references: true, venue_permission: true, code_of_conduct: true },
  });
  const host = await inviteHost(owner, partner);
  const hours = (n) => new Date(Date.now() + n * 3_600_000).toISOString();
  const title = `Morning walk ${randomInt(1e4)}`;
  const event = (await rpc(host.token, "partner_event_save", {
    event: {
      title,
      description: "Five easy kilometres round the lake, then coffee.",
      starts_at: hours(72),
      ends_at: hours(75),
      venue_id: venue,
      capacity: 20,
      price_paise: 20000,
    },
    submit: true,
  })).event_id;
  await rpc(reviewer.token, "admin_event_decide", { event_id: event, decision: "approve" });

  const inviter = await createMember({ name: "Meera", gender: "woman", state: "active", prefix: "9198" });
  const invite = (await rpc(inviter.session.access_token, "create_invite")).code;
  const ravi = await counterpart(browser);

  // ---- An invite code, the notice, a number -----------------------------------
  const digits = `98${String(randomInt(1e8)).padStart(8, "0")}`;
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    permissions: ["camera"],
    locale: "en-IN",
    timezoneId: "Asia/Kolkata",
  });
  app = new App(context, server.url, shots);
  const state = () => one(`select p.onboarding_state from public.profiles p
    join auth.users u on u.id = p.id where u.phone = '91${digits}'`);
  // A tab says what is unread after its name.
  const tab = async (name) => app.tap(new RegExp(`^${name}(,|$)`), "tab");
  const back = async () => app.tap(/^Back$/);

  await app.open("/");
  await app.arrive("/welcome");
  await app.tap("I have an invite");
  await app.arrive("/join");
  await app.type("Invite code", invite);
  await app.tap("Check code");
  await app.see("You're in with an invite to Bengaluru.");
  await app.tap("Continue");
  await consent(app);
  await signIn(app, digits);
  await app.arrive("/onboarding/verify");
  const asha = one(`select id from auth.users where phone = '91${digits}'`);
  check("an invite code leads through consent and the phone to an account", Boolean(asha));

  // ---- The identity check ---------------------------------------------------
  await takeSelfie(app);
  await app.see("We'll ring you");
  await app.tap(/^Updates$/);
  await app.see("Nothing yet.");
  check("while she waits, her updates open", true);
  await app.shot("21-updates-before-joining");
  await back();
  await app.see("We'll ring you");
  const item = (await rpc(safety.token, "admin_verification_queue")).find((e) => e.user_id === asha);
  await rpc(safety.token, "admin_verify_member", {
    verification_id: item.verification_id,
    decision: "pass",
    dob: "1996-02-03",
    legal_name: "Asha Rao",
    doc_kind: "aadhaar",
    doc_last4: "4321",
    face_matches: true,
  });
  await app.tap("Check again");
  await app.arrive("/onboarding/basics/1");
  check("staff pass the check and she goes on", state() === "id_verified", state());

  // ---- Basics, interview, preferences ---------------------------------------
  await app.type("First name", "Asha");
  await app.choose("Woman");
  await app.tap("Next");
  await app.tap("Yes, that's right");
  await app.arrive("/onboarding/basics/2");
  await app.choose(/^Men$/);
  await app.tap("Next");
  await app.arrive("/onboarding/basics/3");
  await app.tap("Choose");
  await app.choose("Indiranagar");
  await app.tap("Next");
  await app.arrive("/onboarding/basics/4");
  await app.choose("Something serious");
  await app.tap("Next");
  await app.arrive("/onboarding/basics/5");
  await app.see("A bit more");
  await app.tap("Save and continue");
  await answerInterview(app);
  await app.arrive("/onboarding/preferences");
  await app.see("What matters to you");
  await app.tap("Continue");
  await app.arrive("/onboarding/profile");
  check("the interview is submitted", state() === "interview_done", state());

  // ---- The profile and its review -------------------------------------------
  const count = (table) => one(`select count(*) from public.${table} where user_id = '${asha}'`);
  const painter = await browser.newPage();
  for (let i = 0; i < 3; i++) {
    const jpeg = await picture(painter, 20 + i * 110, { width: 1500, height: 1700 });
    await app.tap("Add a photo");
    const chooser = app.page.waitForEvent("filechooser");
    await app.tap("Choose from library");
    await (await chooser).setFiles({ name: `picture-${i}.jpg`, mimeType: "image/jpeg", buffer: jpeg });
    await app.tap("Use photo");
    await until(() => count("photos") === String(i + 1), 30);
  }
  await painter.close();
  for (let i = 0; i < 3; i++) {
    await app.tap(`Prompt ${i + 1}`);
    await app.tap("Choose a prompt");
    await app.see("Search prompts");
    await said(app.page, one(`select question from public.prompts where is_active order by sort, id offset ${i} limit 1`)).click();
    await app.see("Save", "button");
    const field = app.page.locator("textarea, input[type=text]").last();
    await field.click();
    await field.pressSequentially("A long walk in Cubbon Park, then filter coffee.", { delay: 5 });
    await app.page.waitForTimeout(300);
    await app.tap(/^Save$/);
    await until(() => count("profile_prompts") === String(i + 1), 30);
    await app.see("Show them who you are.");
  }
  check("three photos and three prompts are saved",
    count("photos") === "3" && count("profile_prompts") === "3", [count("photos"), count("profile_prompts")]);
  await app.tap("Send for review");
  await app.see("Thank you, Asha.");
  await rpc(reviewer.token, "admin_review_profile", { user_id: asha, decision: "approve" });
  if (await app.find("Check again", "button").count()) await app.tap("Check again");
  await app.arrive("/intros");
  await app.see("Your first introductions");
  check("a reviewer approves the profile and introductions open", state() === "active", state());

  // ---- An introduction, and a mutual yes ------------------------------------
  const intro = (await rpc(reviewer.token, "admin_create_intro", {
    a_id: asha,
    b_id: ravi.id,
    note_for_a: "You both like slow Sunday mornings.",
    note_for_b: "You both know where the good coffee is.",
  })).intro_id;
  await app.see("You both like slow Sunday mornings.");
  await app.shot("22-introduction");
  await app.tap("See Ravi's profile");
  await app.see("Why you two");
  await app.tap("Yes to Ravi");
  await app.see("Say yes to Ravi");
  const note = app.page.locator("textarea, input[type=text]").last();
  await note.click();
  await note.pressSequentially("Sambar on Sunday? I'm listening.", { delay: 5 });
  await app.page.waitForTimeout(300);
  await app.tap("Send yes");
  await app.see("You said yes. We'll tell you if it's mutual.");
  await rpc(ravi.token, "respond_to_intro", { intro_id: intro, kind: "yes" });
  await app.see("It's mutual.");
  check("he says yes too and her open screen hears of it", true);

  // ---- Booking --------------------------------------------------------------
  await app.tap("Pick a time");
  await app.arrive(`/dates/book/${intro}`);
  await app.tap("Choose this time");
  await app.see(/asked Ravi to confirm/);
  const [date, slot] = one(`select id || ' ' || slot_id from public.dates where intro_id = '${intro}'`).split(" ");
  await rpc(ravi.token, "book_date", { date_id: date, slot_id: slot });
  await app.see("You're booked");
  check("she picks a time, he confirms, it is booked",
    one(`select status from public.dates where id = '${date}'`) === "booked");
  await app.shot("23-booked");

  // ---- Chat -----------------------------------------------------------------
  await app.tap("Open chat");
  await app.see("Say hello to Ravi");
  const message = app.page.locator("textarea, input[type=text]").last();
  await message.click();
  await message.pressSequentially("See you at the café on the day.", { delay: 8 });
  await app.page.waitForTimeout(300);
  await app.page.keyboard.press("Enter");
  await until(() => one(`select count(*) from public.messages where sender_id = '${asha}'`) === "1", 20);
  const conversation = one(`select conversation_id from public.messages where sender_id = '${asha}'`);
  await rpc(ravi.token, "send_message", {
    id: randomUUID(),
    conversation_id: conversation,
    body: "Looking forward to it.",
  });
  await app.see("Looking forward to it.");
  check("messages go both ways", true);
  await app.shot("24-chat");

  // ---- The day --------------------------------------------------------------
  psql(`update public.venue_slots set starts_at = date_trunc('minute', now()) + interval '20 minutes'
        where id = '${slot}'`);
  await app.restart();
  await app.arrive("/intros");
  await tab("Dates");
  await app.tap("Safety for the day");
  await app.arrive(`/dates/${date}/today`);
  await app.see("Get help now");
  await app.tap("I'm okay");
  await app.see(/You checked in at/);
  check("she checks in on the day",
    one(`select answer from public.date_checkins where date_id = '${date}' and user_id = '${asha}'`) === "all_good");
  await app.shot("25-date-day");

  // ---- Feedback -------------------------------------------------------------
  psql(`update public.venue_slots set starts_at = date_trunc('minute', now()) - interval '4 hours'
        where id = '${slot}'`);
  await app.restart();
  await app.arrive("/intros");
  await tab("Dates");
  await app.tap(/Tell us how it went/);
  if (app.path() !== `/dates/${date}/feedback`) await app.tap(/How did it go with Ravi\?/);
  await app.arrive(`/dates/${date}/feedback`);
  const answer = (name) => app.page.getByRole("radio", { name, exact: true });
  await app.see("Did Ravi come?");
  await answer("Yes").first().click();
  await app.see("Would you meet Ravi again?");
  await answer("Yes, I'd like to").click();
  await answer("Mostly").click();
  await app.see("Did you feel safe?");
  await app.page.mouse.move(195, 500);
  await app.page.mouse.wheel(0, 2000);
  await app.page.waitForTimeout(500);
  await answer("Yes").last().click();
  await app.tap(/^Send$/);
  await app.see("Thank you.");
  check("her feedback is taken",
    one(`select count(*) from public.feedback where date_id = '${date}' and user_id = '${asha}'`) === "1");
  await app.shot("26-feedback");

  // ---- An event and its ticket ----------------------------------------------
  await app.restart();
  await app.arrive("/intros");
  await tab("Events");
  await app.tap(new RegExp(title));
  await app.tap("Reserve a place");
  await app.see("You're going. Your ticket is ready.");
  const ticket = () => one(`select ticket_code from public.event_rsvps
    where event_id = '${event}' and user_id = '${asha}'`);
  psql(`update public.events set starts_at = date_trunc('minute', now()) + interval '30 minutes',
        ends_at = date_trunc('minute', now()) + interval '3 hours' where id = '${event}'`);
  await app.restart();
  await app.arrive("/intros");
  await tab("Events");
  // With a place reserved, the list opens the ticket itself.
  await app.tap(new RegExp(title));
  await app.arrive(`/events/${event}/ticket`);
  await app.see("Show this at the door");
  await app.see(ticket());
  await app.shot("27-ticket");
  await rpc(host.token, "partner_check_in", { event_id: event, ticket_code: ticket() });
  await app.see("You're checked in.");
  check("her ticket is taken at the door and the screen says so", true);

  // ---- Leaving --------------------------------------------------------------
  await app.restart();
  await app.arrive("/intros");
  await tab("You");
  await app.tap(/^Privacy$/);
  await app.see("News and offers");
  await app.page.mouse.move(195, 500);
  await app.page.mouse.wheel(0, 3000);
  await app.page.waitForTimeout(500);
  await app.tap(/^Delete my account/);
  await app.see("erased after 30 days");
  await app.type("Type DELETE to confirm", "DELETE");
  await app.tap("Delete my account");
  await app.see("Your account is closed.");
  await app.shot("28-closed");
  await app.tap(/^Done$/);
  await app.arrive("/welcome");
  check("she deletes her account and is signed out", state() === "deleted", state());

  check("no uncaught errors in the browser", app.errors.length === 0, app.errors.slice(0, 3));
} catch (error) {
  check("the journey finishes", false, String(error?.stack ?? error));
  if (app?.page) {
    console.log(`stopped at ${app.page.url()}`);
    await app.shot("failed").catch(() => {});
  }
} finally {
  await browser?.close();
  server?.close();
  // Nothing real members can be offered may outlive the run.
  if (venue) {
    psql(`update public.events set cancelled_at = now() where venue_id = '${venue}' and cancelled_at is null;
          update public.venues set is_active = false where id = '${venue}'`);
  }
  const [open, matching] = cityBefore.split(",");
  psql(`update public.cities set is_open = ${open}, weekly_matching_open = ${matching} where code = 'blr';
        update public.app_config set value = '${modeBefore}' where key = 'verification_mode';
        update public.app_config set value = '${siteBefore}' where key = 'site_url'`);
}
finish();
