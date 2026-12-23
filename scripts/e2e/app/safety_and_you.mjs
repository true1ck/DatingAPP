// Safety and settings in a real browser against the local stack: a date day
// (share, check in, ask for help with the server out of reach), report, block,
// feedback, and the You tab.
//
//   supabase start, then in apps/mobile:
//     flutter build web --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/safety_and_you.mjs
//
// The calls of the data and support package (consents, export, deletion,
// support) are first made against the real server. Where it lacks them, their
// screens are then driven with stand-in answers shaped as in docs/api.md, and
// reported as such.
//
// SHOTS=<folder> keeps screenshots. WEB_DIR points at another build.
import { mkdirSync } from "node:fs";
import { chromium } from "playwright";
import { check, finish } from "../lib.mjs";
import {
  createMember, createReviewer, env, openApp, press, psql, rpc,
  said, screenText, see, serveApp, sleep,
} from "./support.mjs";

const shots = process.env.SHOTS;
if (shots) mkdirSync(shots, { recursive: true });
const shot = async (page, name) => {
  await sleep(900); // Let transitions settle.
  if (shots) await page.screenshot({ path: `${shots}/${name}.png` });
};

async function until(name, test, timeout = 45_000) {
  const end = Date.now() + timeout;
  for (;;) {
    if (await test()) return;
    if (Date.now() > end) throw new Error(`timed out waiting for ${name}`);
    await sleep(250);
  }
}

const first = (sql) => psql(sql).split("\n")[0];
const count = (from) => Number(psql(`select count(*) from ${from}`));
const field = (page) => page.locator("textarea, input[type=text]").last();
const type = async (page, text) => {
  await field(page).click();
  await field(page).pressSequentially(text, { delay: 5 });
  await sleep(300);
};
const toggle = (page, name) => page.getByRole("switch", { name }).first().click();
// The answers of a question are a radio group, one group per question.
const answers = (page, name) => page.getByRole("radio", { name, exact: true });

const api = `${env.API_URL}/**`;
const site = psql("select value::text from public.app_config where key = 'site_url'");
const app = await serveApp();
const browser = await chromium.launch();
let page;
let venue;
try {
  psql(`update public.app_config set value = '"https://mila.example"' where key = 'site_url'`);
  venue = first(`insert into public.venues (name, city_code, area_id, address, is_test)
    select 'Lantern Cafe', 'blr', id, '4 Museum Road', true from public.areas
    where city_code = 'blr' order by name limit 1 returning id`);

  const asha = await createMember({ name: "Asha", gender: "woman", state: "active" });
  const ravi = await createMember({ name: "Ravi", gender: "man", state: "active" });
  const kiran = await createMember({ name: "Kiran", gender: "man", state: "active" });
  const reviewer = await createReviewer();

  // A booked date that starts in twenty minutes.
  const slot = first(`insert into public.venue_slots (venue_id, starts_at, capacity)
    values ('${venue}', date_trunc('minute', now()) + interval '20 minutes', 5) returning id`);
  const intro = first(`insert into public.introductions (city_code, a_id, b_id, status,
      note_for_a, note_for_b, sent_at, expires_at, mutual_at)
    values ('blr', least('${asha.id}'::uuid, '${ravi.id}'), greatest('${asha.id}'::uuid, '${ravi.id}'),
      'mutual', 'a', 'b', now(), now() + interval '48 hours', now()) returning id`);
  const date = first(`insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
    values ('${intro}', '{}', now(), now() + interval '72 hours') returning id`);
  psql(`update public.dates set status = 'booked', confirmed_at = now(), slot_id = '${slot}'
        where id = '${date}'`);

  // ---- The date day ---------------------------------------------------------
  page = await openApp(browser, app, asha, `/dates/${date}/today`);
  await page.context().grantPermissions(["clipboard-read", "clipboard-write"]);
  await see(page, /at Lantern Cafe/);
  await see(page, "Get help now");
  await shot(page, "01-date-day");

  await press(page, "Share", { exact: true });
  await see(page, "Sharing is on");
  const shared = await page.evaluate(() => navigator.clipboard.readText().catch(() => ""));
  check("sharing makes a link and copies it where there is no share sheet",
    count(`public.share_links where date_id = '${date}' and revoked_at is null`) === 1
      && shared.includes("https://mila.example/s/"), shared);
  await shot(page, "02-sharing-on");
  await press(page, "Stop sharing");
  await until("the link to be revoked", () =>
    count(`public.share_links where date_id = '${date}' and revoked_at is null`) === 0);
  await see(page, "Share my date");
  check("sharing can be stopped", true);

  await press(page, "I'm okay");
  await see(page, /You checked in at/);
  check("checking in reaches the server",
    psql(`select answer from public.date_checkins where date_id = '${date}' and user_id = '${asha.id}'`) === "all_good");
  await shot(page, "03-checked-in");

  await page.context().route(api, (route) => route.abort("internetdisconnected"));
  await press(page, "Get help now");
  await see(page, /doesn't have your alert yet/);
  await see(page, "Call 112");
  await shot(page, "04-help-offline");
  await page.context().unroute(api);
  await until("the alert to arrive", () =>
    psql(`select coalesce(reason, '') from public.date_checkins
          where date_id = '${date}' and user_id = '${asha.id}'`) === "need_help");
  await see(page, /Mila has your alert/);
  check("help asked for with the server out of reach arrives once it is back", true);
  await shot(page, "05-help-sent");

  await page.context().route(api, (route) => route.abort("internetdisconnected"));
  await page.reload();
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, /at Lantern Cafe/);
  await see(page, "Get help now");
  check("reopened with the server out of reach, the date and help are there", true);
  await shot(page, "06-date-day-offline");
  await page.context().unroute(api);
  await page.reload();
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });

  // ---- Report, without a block ---------------------------------------------
  await press(page, "Report or block Ravi");
  await see(page, "Report Ravi");
  await see(page, "In danger now? Call 112.");
  await shot(page, "07-report-sheet");
  const block = page.getByRole("checkbox", { name: "Also block Ravi" });
  const box = await block.boundingBox();
  check("the block that goes with a report is in view as the sheet opens",
    box !== null && box.y >= 0 && box.y + box.height <= page.viewportSize().height, box);
  await said(page, "Something else").click();
  await block.click();
  await press(page, "Send report");
  await see(page, /Your reference is R-[0-9A-F]{8}/);
  check("a report is filed and gives a reference",
    count(`public.reports where reporter_id = '${asha.id}' and reported_id = '${ravi.id}'`) === 1);
  await shot(page, "08-report-sent");
  await press(page, "Done", { exact: true });

  // ---- Feedback -------------------------------------------------------------
  psql(`update public.venue_slots set starts_at = date_trunc('minute', now()) - interval '4 hours'
        where id = '${slot}'`);
  await page.goto(`${app.url}/dates/${date}/feedback`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, "Did Ravi come?");
  await answers(page, "Yes").first().click();
  await see(page, "Would you meet Ravi again?");
  await answers(page, "Yes, I'd like to").click();
  await answers(page, "Mostly").click();
  await see(page, "Did you feel safe?");
  await page.mouse.wheel(0, 2000);
  await sleep(500);
  await answers(page, "Yes").last().click();
  await shot(page, "09-feedback");
  await press(page, "Send", { exact: true });
  await see(page, "Thank you.");
  check("feedback is taken", count(`public.feedback where date_id = '${date}' and user_id = '${asha.id}'`) === 1);
  await shot(page, "10-feedback-thanks");

  // ---- Block from an introduction -------------------------------------------
  await rpc(reviewer, "admin_create_intro", {
    a_id: asha.id, b_id: kiran.id, note_for_a: "You both cook on Sundays.", note_for_b: "You both walk.",
  });
  await page.goto(`${app.url}/intros`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, "You both cook on Sundays.");
  await shot(page, "11-story-with-more");
  await press(page, "Report or block");
  await see(page, "Report Kiran");
  await press(page, "Block without reporting");
  await see(page, "Block Kiran?");
  await press(page, "Block", { exact: true });
  await see(page, "You've blocked Kiran.");
  check("blocking from an introduction", count(`public.blocks where blocker_id = '${asha.id}'`) === 1);
  await press(page, "Done", { exact: true });
  await until("the introduction to go", async () => (await said(page, "You both cook on Sundays.").count()) === 0);
  check("the blocked person's introduction leaves the screen", true);

  // ---- The You tab ----------------------------------------------------------
  await page.goto(`${app.url}/you`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(page, /Asha, 30/);
  await shot(page, "12-you");
  await toggle(page, /Matching/);
  await until("the pause", () => psql(`select paused_at is not null from public.profiles where id = '${asha.id}'`) === "t");
  await see(page, /Paused\. You won't get new introductions\./);
  await toggle(page, /Matching/);
  await until("the resume", () => psql(`select paused_at is null from public.profiles where id = '${asha.id}'`) === "t");
  check("matching is paused and resumed", true);

  const at = async (path, text) => {
    await page.goto(`${app.url}${path}`);
    await page.locator("flt-semantics").first().waitFor({ state: "attached" });
    await see(page, text);
  };

  await at("/you/privacy/blocked", /Kiran/);
  await shot(page, "13-blocked");
  await press(page, "Unblock Kiran");
  await see(page, "Unblock Kiran?");
  await press(page, "Unblock", { exact: true });
  await until("the unblock", () => count(`public.blocks where blocker_id = '${asha.id}'`) === 0);
  await see(page, "You haven't blocked anyone.");
  check("a block can be undone", true);

  await at("/you/help", "In danger now? Call first.");
  await shot(page, "14-help");

  await at("/you/invites", /left\./);
  const before = count(`public.invites where inviter_id = '${asha.id}'`);
  await press(page, "Invite someone");
  await until("the invite", () => count(`public.invites where inviter_id = '${asha.id}'`) === before + 1);
  await see(page, /Copied/);
  const invited = await page.evaluate(() => navigator.clipboard.readText().catch(() => ""));
  check("an invite link is made and copied", invited.includes("https://mila.example/i/"), invited);
  await shot(page, "15-invites");

  psql(`insert into public.notifications (user_id, kind, channel, payload, title, body, route)
        values ('${asha.id}', 'staff_message', 'in_app', '{}', 'About your report', 'We have read it.', '/you/updates')`);
  await at("/you/updates", /About your report/);
  await until("it to be marked read", () =>
    count(`public.notifications where user_id = '${asha.id}' and read_at is null`) === 0);
  check("updates are listed and marked read", true);
  await shot(page, "16-updates");

  await at("/you/notifications", "Safety check-ins are always on.");
  await toggle(page, /Reminders/);
  await until("the setting", () => psql(`select reminders from public.notification_settings where user_id = '${asha.id}'`) === "f");
  check("a notification setting is saved", true);
  await shot(page, "17-notifications");

  // ---- What the server may not have yet --------------------------------------
  const has = (name) => psql(`select to_regprocedure('${name}') is not null`) === "t";
  const built = has("public.get_consents()");
  await at("/you/privacy", "Keep my photos private");
  await toggle(page, /Keep my photos private/);
  await until("private photos", () => psql(`select private_photos from public.profiles where id = '${asha.id}'`) === "t");
  check("private photos is saved", true);
  await sleep(2000);
  check("a missing consent function does not close the app", page.url().endsWith("/you/privacy"), page.url());
  await shot(page, built ? "18-privacy" : "18-privacy-server-lacks-consents");

  if (!built) {
    const sent = {};
    let exportState = null;
    let deletes = 0;
    const json = (route, body, status = 200) => route.fulfill({
      status, contentType: "application/json", body: JSON.stringify(body),
      headers: { "access-control-allow-origin": "*" },
    });
    const stand = async (path, answer) => {
      await page.context().route(`${env.API_URL}${path}`, (route) => {
        const request = route.request();
        if (request.method() === "OPTIONS") {
          return route.fulfill({
            status: 204,
            headers: {
              "access-control-allow-origin": "*",
              "access-control-allow-headers": "*",
              "access-control-allow-methods": "POST, GET, OPTIONS",
            },
          });
        }
        (sent[path] ??= []).push(request.postDataJSON());
        return answer(route);
      });
    };
    const consents = [{ purpose: "marketing", granted: false, notice_version: "v2", at: new Date().toISOString() }];
    await stand("/rest/v1/rpc/get_consents", (route) => json(route, consents));
    await stand("/rest/v1/rpc/set_consent", (route) => route.fulfill({
      status: 204, headers: { "access-control-allow-origin": "*" },
    }));
    await stand("/rest/v1/rpc/get_export", (route) => json(route, exportState));
    await stand("/functions/v1/export-my-data", (route) => {
      exportState = { request_id: "7d0f8f4e-0000-4000-8000-000000000001", status: "done",
        requested_at: new Date().toISOString(), expires_at: new Date(Date.now() + 6 * 864e5).toISOString() };
      return json(route, { request_id: exportState.request_id, status: "pending" });
    });
    await stand("/functions/v1/export-download", (route) => json(route, { url: `${app.url}/__blank` }));
    await stand("/rest/v1/rpc/contact_support", (route) => json(route, { reference: "S-1A2B3C4D" }));
    await stand("/functions/v1/delete-my-account", (route) => {
      deletes += 1;
      return deletes === 1
        ? json(route, { error: { code: "active_date_soon", message: "You have a date soon.", retryable: false } }, 409)
        : json(route, { hard_delete_on: "2027-01-22" });
    });

    await at("/you/privacy", "News and offers");
    await toggle(page, /Usage data/);
    await until("set_consent", () => (sent["/rest/v1/rpc/set_consent"] ?? []).length === 1);
    await shot(page, "19-stub-consents");
    await page.mouse.wheel(0, 2000);
    await press(page, "Request my data");
    await see(page, /Your copy is ready/);
    await shot(page, "20-stub-export-ready");
    await press(page, "Download", { exact: true });
    await until("the download page", () => page.url().endsWith("/__blank"));
    check("stand-in: consent, export and download follow the contract",
      JSON.stringify(sent["/rest/v1/rpc/set_consent"][0]) === '{"purpose":"analytics","granted":true}'
        && sent["/functions/v1/export-download"][0].request_id === exportState.request_id,
      sent);

    await at("/you/help/contact", "Send message");
    await said(page, "Help with the app").click();
    await type(page, "A message from the browser check.");
    await press(page, "Send message");
    await see(page, /S-1A2B3C4D/);
    check("stand-in: support gives a reference",
      sent["/rest/v1/rpc/contact_support"][0].topic === "help", sent);
    await shot(page, "21-stub-contact-sent");

    await at("/you/privacy/delete", /erased after 30 days/);
    await shot(page, "22-delete");
    await type(page, "DELETE");
    await press(page, "Delete my account");
    await see(page, "You have a date soon. Deleting now cancels it.");
    await shot(page, "23-stub-delete-date-soon");
    await press(page, "Delete and cancel my date");
    await see(page, "Your account is closed.");
    await shot(page, "24-stub-deleted");
    const bodies = sent["/functions/v1/delete-my-account"];
    check("stand-in: deletion asks again for a near date, as the contract says",
      JSON.stringify(bodies) === JSON.stringify([
        { confirm: "DELETE", even_with_date: false }, { confirm: "DELETE", even_with_date: true },
      ]), bodies);
    await press(page, "Done", { exact: true });
    await until("sign-out", () => page.url().endsWith("/welcome"));
    check("closing the account signs out", true);
    for (const path of Object.keys(sent)) await page.context().unroute(`${env.API_URL}${path}`);
  }

  // ---- Other shapes -----------------------------------------------------------
  psql(`update public.venue_slots set starts_at = date_trunc('minute', now()) + interval '10 minutes'
        where id = '${slot}'`);
  for (const [name, width, height, colorScheme] of [
    ["small-dark", 320, 568, "dark"],
    ["folded", 673, 841, "light"],
    ["landscape", 844, 390, "light"],
  ]) {
    const other = await openApp(browser, app, ravi, `/dates/${date}/today`, {
      viewport: { width, height }, colorScheme,
    });
    page = other;
    await see(other, "Get help now");
    await shot(other, `30-${name}-date-day`);
    // The report sheet is opened from the screen it is about.
    await press(other, "Report or block Asha");
    await see(other, "In danger now? Call 112.");
    await shot(other, `31-${name}-report`);
    for (const [path, text, label] of [
      ["/you", /Ravi, 30/, "you"],
      ["/you/help", "In danger now? Call first.", "help"],
    ]) {
      await at(path, text);
      await shot(other, `31-${name}-${label}`);
    }
    check(`no page errors at ${name}`, !other.problems.some((p) => p.startsWith("Error")), other.problems);
    await other.context().close();
  }
} catch (error) {
  check("the run finishes", false, String(error));
  if (page) {
    console.log(await screenText(page).catch(() => ""));
    console.log(page.problems?.slice(-10));
    await shot(page, "failure");
  }
} finally {
  psql(`update public.app_config set value = '${site.replaceAll("'", "''")}'::jsonb where key = 'site_url'`);
  await browser.close();
  app.close();
}
finish();
