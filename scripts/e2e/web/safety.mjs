// The safety, member and staff pages, and the page a trusted contact opens,
// through a browser: a shared date that ends, a call for help and a missed
// check-in closed, a report claimed and ending in a ban, a disputed no-show and
// its refund, an appeal, searches, an invitation and the second step. Run with
// the local stack and the web app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { chromium } from "playwright";
import { INTERNAL_API, received, startFakes } from "../lib.mjs";
import {
  as,
  check,
  cleanUp,
  createPhoneUser,
  createStaff,
  finish,
  look,
  member,
  psql,
  signInWithLink,
  sleep,
  stackConfig,
  storePhoto,
  totp,
  watchPolicy,
  web,
} from "./lib.mjs";

const PHONES = Array.from({ length: 9 }, (_, i) => `9198000000${61 + i}`);
const CAFE = "E2E Lantern";
const browser = await chromium.launch();

async function visitor(options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
  const page = await context.newPage();
  const blocked = options.javaScriptEnabled === false ? [] : await watchPolicy(page);
  return { context, page, blocked };
}

async function signedIn(email) {
  const visit = await visitor();
  await signInWithLink(visit.page, email);
  return visit;
}

const MINE = `(select id from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")}))`;

function clean() {
  psql(`delete from public.ops_alerts a using public.reports r
          where (r.reporter_id in ${MINE} or r.reported_id in ${MINE})
            and a.context ->> 'report_id' = r.id::text;
        delete from public.ops_alerts a using public.date_checkins c
          where c.user_id in ${MINE} and a.context ->> 'checkin_id' = c.id::text;
        delete from public.reports where reporter_id in ${MINE} or reported_id in ${MINE};
        delete from public.support_requests where user_id in ${MINE};
        delete from public.refunds where payment_id in (
          select id from public.payments where user_id in ${MINE});
        delete from public.payments where user_id in ${MINE};
        delete from public.introductions where a_id in ${MINE} or b_id in ${MINE};
        delete from public.venue_slots where venue_id in (
          select id from public.venues where name = '${CAFE}');
        delete from public.venues where name = '${CAFE}';`);
  cleanUp(PHONES);
}

/** Two members with a booked date starting `minutes` from now. */
function bookedDate(venue, one, two, minutes) {
  const slot = psql(`insert into public.venue_slots (venue_id, starts_at, capacity)
    values ('${venue}', date_trunc('minute', now()) + interval '${minutes} minutes', 5)
    returning id`).split("\n")[0];
  const intro = psql(`insert into public.introductions (city_code, a_id, b_id, status,
      note_for_a, note_for_b, sent_at, expires_at, mutual_at)
    values ('blr', least('${one}'::uuid, '${two}'), greatest('${one}'::uuid, '${two}'),
      'mutual', 'a', 'b', now(), now() + interval '48 hours', now())
    returning id`).split("\n")[0];
  const id = psql(`insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
    values ('${intro}', '{}', now(), now() + interval '72 hours') returning id`).split("\n")[0];
  psql(`select public.slot_take('${slot}');
    update public.dates set status = 'booked', confirmed_at = now(), slot_id = '${slot}'
    where id = '${id}'`);
  return { id, slot };
}

const moveSlot = (slot, interval) =>
  psql(`update public.venue_slots set starts_at = date_trunc('minute', now()) ${interval}
        where id = '${slot}'`);

async function world() {
  const venue = psql(`insert into public.venues (name, city_code, area_id, address)
    select '${CAFE}', 'blr', id, '4 Museum Road' from public.areas
    where city_code = 'blr' and name = 'Indiranagar' returning id`).split("\n")[0];
  const ids = {};
  const names = ["Asha", "Ravi", "Meera", "Kiran", "Devi", "Nisha", "Arjun"];
  for (const [i, name] of names.entries()) {
    const gender = ["Asha", "Meera", "Devi", "Nisha"].includes(name) ? "woman" : "man";
    ids[name] = await member(
      PHONES[i],
      `first_name = '${name}', gender = '${gender}', birth_date = date '1996-02-03',
       city_code = 'blr', onboarding_state = 'active',
       interested_in = array['${gender === "woman" ? "man" : "woman"}']::public.gender[],
       area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar')`,
    );
    // What a member has agreed to, without which they can't act.
    psql(`insert into public.consents (user_id, purpose, notice_version, granted)
          values ('${ids[name]}', 'core_service', public.cfg('consent_notice_version') #>> '{}', true)`);
  }

  await storePhoto(ids.Kiran, 0);

  const tonight = bookedDate(venue, ids.Asha, ids.Ravi, 20);

  // A report from a chat, about someone with another date to come.
  const second = bookedDate(venue, ids.Meera, ids.Kiran, 26 * 60);
  const other = bookedDate(venue, ids.Devi, ids.Kiran, 50 * 60);
  const chat = psql(`select id from public.conversations where date_id = '${second.id}'`);
  psql(`insert into public.messages (id, conversation_id, sender_id, body, delivered_at)
        values ('${randomUUID()}', '${chat}', '${ids.Kiran}', 'Send me some money before we meet.', now())`);

  // Two accounts of who turned up.
  const past = bookedDate(venue, ids.Nisha, ids.Arjun, 5 * 24 * 60);
  // Both speak while the date is still open, and only then is it two days old:
  // the server's own clock runs every minute and would settle a lone claim.
  moveSlot(past.slot, "- interval '4 hours'");
  psql(`insert into public.payments (user_id, date_id, purpose, amount_paise, status,
          idempotency_key, razorpay_order_id, razorpay_payment_id)
        values ('${ids.Nisha}', '${past.id}', 'date_pass', 39900, 'captured', '${randomUUID()}',
          'order_e2e_${randomUUID().slice(0, 12)}', 'pay_e2e_${randomUUID().slice(0, 12)}')`);
  as(ids.Nisha, `public.submit_feedback('${past.id}', false)`);
  as(ids.Arjun, `public.submit_feedback('${past.id}', true, 'no', 'yes', true, 'I waited by the door.')`);
  moveSlot(past.slot, "- interval '49 hours'");
  psql("select public.finish_dates()");

  return { venue, ids, tonight, second, other, past };
}

async function sharedPage({ ids, tonight }) {
  const url = as(ids.Asha, `public.create_share_link('${tonight.id}') ->> 'url'`);
  const path = new URL(url).pathname;
  const { context, page, blocked } = await visitor();
  const response = await page.goto(`${web}${path}`);
  const headers = response.headers();
  check("a friend opens the link without signing in", response.status() === 200, response.status());
  check("it is never cached", /no-store/.test(headers["cache-control"] ?? ""), headers["cache-control"]);
  check("or indexed", /noindex/.test(headers["x-robots-tag"] ?? ""), headers["x-robots-tag"]);
  check("and sends no referrer", headers["referrer-policy"] === "no-referrer", headers["referrer-policy"]);
  const robots = await page.locator('meta[name="robots"]').first().getAttribute("content");
  check("the page says so too", /noindex/.test(robots ?? ""), robots);
  const text = await page.locator("body").innerText();
  check(
    "they see who, where and how the check-in stands",
    text.includes("Asha's date") && text.includes(CAFE) && text.includes("4 Museum Road") &&
      text.includes("Not time to check in yet") && text.includes("112"),
    text,
  );
  const html = await page.content();
  check("and nothing about the other person", !html.includes("Ravi") && !html.includes(ids.Ravi), null);
  check("no sign-in cookie is set", (await context.cookies()).length === 0, await context.cookies());
  await look(page, "share-live");
  check("shared date: nothing blocked by the script policy", blocked.length === 0, blocked);

  as(ids.Asha, `public.revoke_share_link('${tonight.id}')`);
  const ended = await page.goto(`${web}${path}`);
  const after = await page.locator("body").innerText();
  check(
    "a link that has been stopped says so",
    ended.status() === 404 && after.includes("This link has ended") && !after.includes("Asha"),
    [ended.status(), after],
  );
  await look(page, "share-ended");
  for (const bad of ["/s/short", "/s/AAAAAAAAAAAAAAAAAAAAAAAA"]) {
    const none = await page.goto(`${web}${bad}`);
    check(`${bad} shows the same`, none.status() === 404 && /This link has ended/.test(await page.locator("body").innerText()), none.status());
  }
  await context.close();
}

/** Ravi asks for help; Asha's check-in is missed. */
function escalate({ ids, tonight }) {
  as(ids.Ravi, `public.checkin('${tonight.id}', 'need_help')`);
  moveSlot(tonight.slot, "- interval '80 minutes'");
  psql(`update public.date_checkins set due_at = now() - interval '35 minutes'
          where date_id = '${tonight.id}' and user_id = '${ids.Asha}';
        select public.run_checkins();`);
}

/** Whether a private photo really arrived (the script policy and storage allow it). */
async function loads(page, alt) {
  const image = page.getByAltText(alt);
  await image.scrollIntoViewIfNeeded();
  await page.waitForLoadState("networkidle");
  return image.evaluate((img) => img.complete && img.naturalWidth > 0);
}

async function incidents(page, { ids }) {
  await page.goto(`${web}/admin`);
  check(
    "the overview leads with safety",
    (await page.getByRole("heading", { name: "Safety" }).count()) === 1 &&
      (await page.getByRole("link", { name: "Open incident" }).count()) >= 1,
    await page.getByRole("main").innerText(),
  );

  await page.goto(`${web}/admin/safety`);
  const items = page.getByRole("main").getByRole("article");
  const headings = await items.getByRole("heading").allInnerTexts();
  // Other suites may have left items of their own: only these are compared.
  const at = (heading) => headings.indexOf(heading);
  check(
    "incidents come before reports, urgent first",
    at("Asked for help: Ravi") >= 0 &&
      at("Missed check-in: Asha") >= 0 &&
      Math.max(at("Asked for help: Ravi"), at("Missed check-in: Asha")) <
        at("Disputed no-show: Arjun"),
    headings,
  );
  check("the tab shows how many are open", /^\(\d+\) Safety/.test(await page.title()), await page.title());
  const help = items.filter({ hasText: "Asked for help: Ravi" });
  const tel = await help.getByRole("link", { name: "Call Ravi" }).getAttribute("href");
  check("the member can be phoned from the queue", tel === `tel:+${PHONES[1]}`, tel);
  await look(page, "safety-queue");
  await page.getByRole("link", { name: /^Incidents \(/ }).click();
  await page.waitForURL(/show=incidents/);
  await page.waitForLoadState("networkidle");
  const alone = await items.getByRole("heading").allInnerTexts();
  check(
    "incidents can be seen alone",
    alone.includes("Asked for help: Ravi") &&
      alone.includes("Missed check-in: Asha") &&
      (await items.getByRole("link", { name: "Open report" }).count()) === 0,
    alone,
  );

  await help.getByRole("link", { name: "Open incident" }).click();
  await page.waitForURL(/safety\/checkin\//);
  const text = await page.getByRole("main").innerText();
  check(
    "the incident says who, where and what to do first",
    text.includes("Call Ravi now") && text.includes("4 Museum Road") &&
      text.includes("Get help now") && text.includes("Call 112"),
    text,
  );
  await look(page, "safety-incident");
  await page.getByRole("button", { name: /stop the alerts/ }).click();
  await page.waitForURL(/done=taken/);
  const claimed = psql(`select count(*) from public.date_checkins
                        where user_id = '${ids.Ravi}' and claimed_by is not null`);
  check("picking it up claims it and stops the repeat alerts", claimed === "1", claimed);

  await page.getByLabel("Safe: I reached them and they're fine").check();
  await page.getByLabel("Note for the record").fill("Spoke on the phone. Ravi is at home.");
  await page.getByRole("button", { name: "Close incident" }).click();
  await page.waitForURL(/done=checkin_closed/);
  const closed = psql(`select outcome || ':' || resolution_note from public.date_checkins
                       where user_id = '${ids.Ravi}'`);
  check("it is closed with what happened", closed === "safe:Spoke on the phone. Ravi is at home.", closed);
  const his = items.filter({ has: page.getByRole("heading", { name: /: Ravi$/ }) });
  check("and leaves the queue", (await his.count()) === 0, await items.allInnerTexts());

  await items.filter({ hasText: "Missed check-in: Asha" }).getByRole("link", { name: "Open incident" }).click();
  await page.waitForURL(/safety\/checkin\//);
  await page.getByLabel(/^Unreachable/).check();
  await page.getByLabel("Note for the record").fill("Three calls, no answer.");
  await page.getByRole("button", { name: "Close incident" }).click();
  await page.waitForURL(/done=checkin_closed/);
}

function fileReport({ ids, second }) {
  const chat = psql(`select id from public.conversations where date_id = '${second.id}'`);
  const report = as(
    ids.Meera,
    `public.report_user('${ids.Kiran}', 'chat', '${chat}', 'scam', 'Asked for money.')`,
  );
  return JSON.parse(report).report_id;
}

async function reportToBan(page, { ids, other }, report) {
  await page.goto(`${web}/admin/safety`);
  const item = page.getByRole("article").filter({ hasText: "Scam or asking for money: Kiran" });
  await item.getByRole("link", { name: "Open report" }).click();
  await page.waitForURL(new RegExp(report));
  const text = await page.getByRole("main").innerText();
  check(
    "the report shows the account of it, both people and the copied chat",
    text.includes("Asked for money.") && text.includes("Meera") &&
      text.includes("Send me some money before we meet.") && text.includes("other dates to come") &&
      text.includes("Devi"),
    text,
  );
  check("with their photo as it was", await loads(page, "Photo 1 of Kiran"), null);
  await look(page, "safety-report");
  await page.getByRole("button", { name: "I'm on it" }).click();
  await page.waitForURL(/done=claim/);
  const status = () => psql(`select status from public.reports where id = '${report}'`);
  check("claiming it says someone is on it", status() === "in_review", status());
  await page.goto(`${web}/admin/safety`);
  const mine = await page.getByRole("article").filter({ hasText: "You're on it" }).count();
  check("and the queue says who", mine > 0, String(mine));
  await page.goto(`${web}/admin/safety/${report}`);

  // A second tab, left behind by someone slower.
  const stale = await page.context().newPage();
  await stale.goto(`${web}/admin/safety/${report}`);

  const upcoming = page.getByRole("listitem").filter({ hasText: "Devi" });
  await upcoming.getByText("Cancel this date").click();
  await upcoming.getByLabel("Why", { exact: true }).fill("Reported for asking for money.");
  await upcoming.getByRole("button", { name: "Cancel the date" }).click();
  await page.waitForURL(/done=date_cancelled/);
  const date = psql(`select status from public.dates where id = '${other.id}'`);
  check("their other date can be called off from the report", date === "cancelled", date);

  await page.getByText("Ban this member").click();
  await page.locator("#ban-note").fill("Asked members for money.");
  await page.getByRole("button", { name: "Ban member" }).click();
  await page.waitForURL(/done=ban/);
  const state = psql(`select onboarding_state from public.profiles where id = '${ids.Kiran}'`);
  check("banning closes the report and bans them", state === "banned" && status() === "actioned", [state, status()]);
  const closed = await page.getByRole("main").innerText();
  check("which then shows the decision", closed.includes("Closed: action taken"), closed);

  await stale.getByText("Dismiss this report").click();
  await stale.locator("#dismiss-note").fill("Nothing to see.");
  await stale.getByRole("button", { name: "Dismiss report" }).click();
  const alert = stale.getByRole("main").getByRole("alert");
  await alert.waitFor();
  check("a decision already made can't be made again", /already closed/.test(await alert.innerText()), await alert.innerText());
  await stale.close();
}

async function noShow(page, { ids }) {
  await page.goto(`${web}/admin/safety?show=no-shows`);
  await page
    .getByRole("article")
    .filter({ hasText: "Disputed no-show: Arjun" })
    .getByRole("link", { name: "Open report" })
    .click();
  await page.waitForURL(/safety\/[0-9a-f-]{36}$/);
  const text = await page.getByRole("main").innerText();
  check(
    "a dispute shows both accounts side by side",
    text.includes("Who turned up") && text.includes("did not turn up") &&
      text.includes("I waited by the door.") && text.includes("can refund it"),
    text,
  );
  check(
    "and words the decision from whoever says the other didn't come",
    text.includes("Nisha says Arjun didn't turn up.") && text.includes("Uphold: Arjun didn't come"),
    text,
  );
  check("safety staff can't refund", (await page.getByText("Refund this payment").count()) === 0, null);
  await look(page, "safety-no-show");
  const address = page.url();

  const support = await signedIn("support@e2e.test");
  await support.page.goto(`${web}/admin/members/${ids.Nisha}`);
  await support.page.getByText("Refund this payment").click();
  const amount = support.page.getByLabel("Amount in rupees");
  await amount.fill("500");
  await support.page
    .locator("details")
    .filter({ hasText: "Refund this payment" })
    .getByLabel("Why", { exact: true })
    .fill("Goodwill after the dispute.");
  await support.page.getByRole("button", { name: "Refund", exact: true }).click();
  const alert = support.page.getByRole("main").getByRole("alert");
  await alert.waitFor();
  check("more than was paid is refused", /more than is left/.test(await alert.innerText()), await alert.innerText());
  await amount.fill("100");
  await support.page.getByRole("button", { name: "Refund", exact: true }).click();
  await support.page.waitForURL(/done=refunded/);
  const refund = psql(`select r.amount_paise from public.refunds r join public.payments p on p.id = r.payment_id
                       where p.user_id = '${ids.Nisha}'`);
  check("support staff refund part of it", refund === "10000", refund);

  const menu = await support.page
    .getByRole("navigation", { name: "Sections" })
    .getByRole("link")
    .allInnerTexts();
  const member = await support.page.getByRole("main").innerText();
  check(
    "and see no suspend, ban or photos",
    !menu.join().includes("Safety") && !/^(Suspend|Ban)$/m.test(member) &&
      (await support.page.getByRole("main").getByRole("img").count()) === 0,
    member,
  );
  await look(support.page, "member-support");
  await support.page.goto(address);
  check("nor can they open a report", /denied=1/.test(support.page.url()), support.page.url());
  await support.context.close();

  const owner = await signedIn("owner@e2e.test");
  await owner.page.goto(address);
  await owner.page.getByText("Refund this payment").click();
  const rest = owner.page.getByLabel("Amount in rupees");
  check("the report offers what is left to refund", (await rest.inputValue()) === "299", await rest.inputValue());
  await owner.page.getByLabel("Why", { exact: true }).fill("Refunding the rest after the dispute.");
  await owner.page.getByRole("button", { name: "Refund", exact: true }).click();
  await owner.page.waitForURL(/safety\/[0-9a-f-]{36}\?done=refunded/);
  const after = await owner.page.getByRole("main").innerText();
  const total = psql(`select sum(r.amount_paise) from public.refunds r join public.payments p on p.id = r.payment_id
                      where p.user_id = '${ids.Nisha}'`);
  check("an owner refunds it from the report", total === "39900" && /nothing left to refund/i.test(after), [total, after]);
  await owner.context.close();

  await page.getByText("Lift: don't penalise anyone").click();
  await page.locator("#lift-note").fill("Both were there; no penalty.");
  await page.getByRole("button", { name: "Lift the claim" }).click();
  await page.waitForURL(/done=noshow_lifted/);
  const settled = psql(`select string_agg(distinct f.no_show_outcome, ',') || ':' ||
                          (select status from public.reports where id = '${address.split("/").at(-1)}')
                        from public.feedback f where f.date_id in (
                          select d.id from public.dates d join public.introductions i on i.id = d.intro_id
                          where i.a_id = '${ids.Nisha}' or i.b_id = '${ids.Nisha}')
                        and f.no_show_outcome is not null`);
  check("safety staff decide the claim, and the report closes", settled === "lifted:dismissed", settled);
}

async function appealAndMembers(page, { ids }) {
  await page.goto(`${web}/admin/safety/bans`);
  await look(page, "safety-bans");
  await page.getByLabel("Find the person appealing").fill(PHONES[3].slice(2));
  await page.getByRole("button", { name: "Search" }).click();
  const found = page.getByRole("list", { name: "Found" }).getByRole("listitem");
  await found.first().waitFor();
  check("a banned person is found by phone", (await found.count()) === 1 && /Banned/.test(await found.innerText()), await found.allInnerTexts());
  check("and the number stays out of the address", !page.url().includes(PHONES[3].slice(2)), page.url());
  await found.getByRole("link", { name: /Kiran/ }).click();
  await page.waitForURL(new RegExp(ids.Kiran));
  await page.getByText("Lift the ban").click();
  await page.locator("#unban-note").fill("The messages were from a shared phone.");
  await page.getByRole("button", { name: "Lift ban" }).click();
  await page.waitForURL(/done=unbanned/);
  const state = psql(`select onboarding_state from public.profiles where id = '${ids.Kiran}'`);
  check("lifting the ban restores the account", state === "active", state);

  await page.goto(`${web}/admin/members`);
  await look(page, "members");
  await page.getByLabel("Phone number, first name or id").fill("Ash");
  await page.getByRole("button", { name: "Search" }).click();
  await found.first().waitFor();
  await found.getByRole("link", { name: /Asha/ }).first().click();
  await page.waitForURL(new RegExp(ids.Asha));
  await look(page, "member");
  const profile = () =>
    psql(`select coalesce(suspended_at is not null, false)::text || ':' || coalesce(suspend_reason, '')
          from public.profiles where id = '${ids.Asha}'`);
  await page.getByText("Suspend", { exact: true }).click();
  await page.locator("#suspend-note").fill("Checking a complaint.");
  await page.getByRole("button", { name: "Suspend member" }).click();
  await page.waitForURL(/done=suspended/);
  check("a member is suspended, with why", profile() === "true:Checking a complaint.", profile());
  const memberPage = page.url().split("?")[0];
  await appeal(page, ids);
  check("and the suspension lifted", profile() === "false:", profile());
  await page.goto(memberPage);
  await page.getByText("Send them a message").click();
  await page.locator("#message-text").fill("Thanks for your patience.");
  await page.getByRole("button", { name: "Send message" }).click();
  await page.waitForURL(/done=messaged/);
  const sent = psql(`select count(*) > 0 from public.notifications
                     where user_id = '${ids.Asha}' and kind = 'staff_message'
                       and payload ->> 'text' = 'Thanks for your patience.'`);
  check("a message reaches them", sent === "t", sent);
  const history = await page.getByRole("main").innerText();
  check("and the history says what was done", history.includes("Sent a message by you") && history.includes("Suspended by you"), history);
}

/** A suspended member writes; the list of bans shows it, is answered and lifted there. */
async function appeal(page, ids) {
  as(ids.Asha, `public.contact_support('grievance', 'Please look at my suspension again.')`);
  await page.goto(`${web}/admin/safety/bans`);
  const held = page.getByRole("article").filter({ hasText: "Checking a complaint." });
  const words = await held.innerText();
  check(
    "the list shows who is held back, why, and what they wrote",
    /Suspended/.test(words) && words.includes("Please look at my suspension again.") &&
      /Reply to ML-/.test(words),
    words,
  );
  await look(page, "safety-bans-appeal");

  await held.locator("summary", { hasText: /^Reply to/ }).click();
  await held.getByLabel("Reply", { exact: true }).fill("We are looking at it today.");
  await held.getByRole("button", { name: "Send reply" }).click();
  await page.waitForURL(/safety\/bans\?done=replied/);
  const sent = psql(`select count(*) from public.support_replies r
                     join public.support_requests q on q.id = r.request_id
                     where q.user_id = '${ids.Asha}'`);
  check("safety staff answer the appeal from the list", sent === "1", sent);

  await page.goto(`${web}/admin/safety/bans`);
  await held.locator("summary", { hasText: "Lift the suspension" }).click();
  await held.getByLabel("Why", { exact: true }).fill("Nothing in it.");
  await held.getByRole("button", { name: "Lift suspension" }).click();
  await page.waitForURL(/safety\/bans\?done=unsuspended/);
}

/**
 * A reviewer sends a held message to safety; safety reads it, dismisses it by
 * mistake, opens it again and closes the account as under age. The database
 * calls the functions, which erase the account, refuse the number and text them.
 */
async function underAge(page, { venue }) {
  const [vani, tarun] = [PHONES[7], PHONES[8]];
  const ids = {};
  for (const [phone, name, gender] of [[vani, "Vani", "woman"], [tarun, "Tarun", "man"]]) {
    // Made by the sign-in service itself: it has to be able to delete them again.
    ids[name] = await createPhoneUser(phone);
    psql(`update public.profiles set first_name = '${name}', gender = '${gender}',
            birth_date = date '1996-02-03', city_code = 'blr', onboarding_state = 'active'
          where id = '${ids[name]}'`);
  }
  psql(`insert into public.verifications (user_id, provider, provider_ref, status, completed_at, step)
        values ('${ids.Tarun}', 'manual', 'e2e-${ids.Tarun}', 'passed', now(), 'done')`);
  const date = bookedDate(venue, ids.Vani, ids.Tarun, 30 * 60);
  const chat = psql(`select id from public.conversations where date_id = '${date.id}'`);
  const message = randomUUID();
  psql(`insert into public.messages (id, conversation_id, sender_id, body, held)
        values ('${message}', '${chat}', '${ids.Tarun}', 'I am only nineteen, do not tell.', true)`);
  const queued = psql(`insert into public.moderation_queue (item_type, item_id, user_id, reason)
    values ('message', '${message}', '${ids.Tarun}', 'chat_hold') returning id`).split("\n")[0];
  const reviewer = await createStaff("second@e2e.test", "reviewer");
  const report = JSON.parse(
    as(reviewer, `public.admin_moderate_to_safety('${queued}', 'underage', 'Says he is nineteen.')`),
  ).report_id;

  await page.goto(`${web}/admin/safety`);
  const item = page.getByRole("article").filter({ hasText: "Under age: Tarun" });
  check("the queue says a reviewer sent it",
    (await item.innerText()).includes("From a reviewer (second@e2e.test)"), await item.innerText());
  await page.goto(`${web}/admin/safety/${report}`);
  const text = await page.getByRole("main").innerText();
  check("and the report names them and the person written to",
    text.includes("What the reviewer wrote") && text.includes("second@e2e.test") &&
      text.includes("Written to (not the one reported)") && /Vani/.test(text) &&
      !text.includes("Someone ·") && !text.includes("Call the person who raised this"), text);
  await look(page, "safety-from-reviewer");

  await page.getByText("Dismiss this report").click();
  await page.locator("#dismiss-note").fill("Pressed by mistake.");
  await page.getByRole("button", { name: "Dismiss report" }).click();
  await page.waitForURL(/done=dismiss/);
  await page.getByText("Reopen this report").click();
  await page.locator("#reopen-report-note").fill("I dismissed it by mistake.");
  await page.getByRole("button", { name: "Reopen the report" }).click();
  await page.waitForURL(/done=reopened/);
  const status = () => psql(`select status from public.reports where id = '${report}'`);
  check("a mistaken dismiss is opened again", status() === "in_review", status());

  // What the database needs to call the functions, and a template for the text.
  const secret = /^CRON_SECRET=(.*)$/m.exec(
    readFileSync(new URL("../../../supabase/functions/.env", import.meta.url), "utf8"),
  )[1];
  await startFakes();
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secret}', 'cron_secret');
        update public.notification_templates set dlt_template_id = 'e2e-age'
          where kind = 'account_closed_age'`);
  try {
    await page.getByText("Close the account as under age").click();
    await page.locator("#underage-note").fill("Wrote that he is nineteen; confirmed on a call.");
    await page.getByLabel(/^I have checked/).check();
    await look(page, "safety-close-underage");
    await page.getByRole("button", { name: "Close as under age" }).click();
    await page.waitForURL(/done=underage_closed/);
    check("safety closes the account from the report", status() === "actioned", status());

    const gone = () => psql(`select count(*) from auth.users where id = '${ids.Tarun}'`) === "0";
    let texted = false;
    for (let i = 0; i < 90 && !(gone() && texted); i++) {
      texted ||= (await received("sms")).some((m) => m.to === `+${tarun}`);
      await sleep(1000);
    }
    check("the account is erased", gone(), psql(`select error from public.access_changes where user_id = '${ids.Tarun}'`));
    check("he is texted", texted, null);
    const blocked = psql(`select count(*) from public.blocked_phones
      where reason = 'underage' and expires_at > now() + interval '89 days'`);
    check("and the number is refused for 90 days", Number(blocked) >= 1, blocked);
    // The result of a send is written a moment after the provider has it.
    const kept = () => psql(`select count(*) from public.notifications
      where kind = 'account_closed_age' and payload ? 'to_phone'`);
    for (let i = 0; i < 20 && kept() !== "0"; i++) await sleep(500);
    check("without keeping the number with the text", kept() === "0", kept());
    const told = psql(`select count(*) from public.notifications
      where user_id = '${ids.Vani}' and kind = 'date_cancelled' and payload ->> 'date_id' = '${date.id}'`);
    check("and the other person hears the date is off", Number(told) >= 1, told);
  } finally {
    psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
          delete from public.blocked_phones where reason = 'underage';
          delete from public.notifications where kind = 'account_closed_age';
          delete from public.reports where id = '${report}';
          update public.notification_templates set dlt_template_id = null
            where kind = 'account_closed_age'`);
  }
}

async function staff() {
  const owner = await signedIn("owner@e2e.test");
  const page = owner.page;
  await page.goto(`${web}/admin/safety/bans`);
  const recent = await page.getByRole("main").innerText();
  check("an owner sees recent decisions", recent.includes("Ban lifted") && recent.includes("Banned"), recent);

  await page.goto(`${web}/admin/mfa`);
  const optional = await page.getByRole("main").innerText();
  check("an optional second step says so, and can be left",
    optional.includes("A second step is optional here") &&
      (await page.getByRole("link", { name: "Back to the admin tool" }).count()) === 1, optional);

  await page.goto(`${web}/admin/staff`);
  await look(page, "staff");
  await page.getByLabel("Work email").fill("invitee@e2e.test");
  await page.getByLabel("Role", { exact: true }).selectOption("support");
  await page.getByRole("button", { name: "Invite" }).click();
  const link = page.getByLabel("Sign-in link");
  const mailed = page.getByRole("status").filter({ hasText: "We emailed" });
  await link.or(mailed).waitFor();
  const granted = () =>
    psql(`select coalesce(string_agg(r.role::text, ','), '') from public.staff_roles r
          join auth.users u on u.id = r.user_id
          where u.email = 'invitee@e2e.test' and r.revoked_at is null`);
  check("an owner invites support staff", granted() === "support", granted());
  if (await link.count()) {
    const url = await link.inputValue();
    check("the link is shown, not put in the address", url.startsWith(web) && !page.url().includes("token"), url);
    await look(page, "staff-invited");
    const invitee = await visitor();
    await invitee.page.goto(url);
    await invitee.page.getByRole("button", { name: "Sign in" }).click();
    await invitee.page.waitForURL(/\/admin$/);
    check("and it signs them in", true, null);
    await invitee.context.close();
  } else {
    console.log("skip the invitation link: this stack sends mail");
  }

  await page.goto(`${web}/admin/staff`);
  const row = page.getByRole("row").filter({ hasText: "invitee@e2e.test" });
  await row.getByText("Support: remove").click();
  await row.getByRole("button", { name: "Remove Support" }).click();
  await page.waitForURL(/done=removed/);
  check("and takes the role away again", granted() === "", granted());

  const owners = psql("select count(*) from public.staff_roles where role = 'owner' and revoked_at is null");
  if (owners === "1") {
    const me = page.getByRole("row").filter({ hasText: "owner@e2e.test" });
    await me.getByText("Owner: remove").click();
    await me.getByRole("button", { name: "Remove Owner" }).click();
    const alert = me.getByRole("alert");
    await alert.waitFor();
    check("the last owner can't be removed", /always be an owner/.test(await alert.innerText()), await alert.innerText());
  }
  check("staff pages: nothing blocked by the script policy", owner.blocked.length === 0, owner.blocked);
  await owner.context.close();
}

async function secondStep() {
  if (!/\[auth\.mfa\.totp\][^[]*?\nverify_enabled\s*=\s*true/.test(stackConfig)) {
    console.log("skip second step: authenticator codes are off in supabase/config.toml");
    return;
  }
  const before = psql("select value::text from public.app_config where key = 'staff_mfa_required'");
  psql("update public.app_config set value = 'true' where key = 'staff_mfa_required'");
  let secret;
  try {
    const { context, page } = await visitor();
    await signInWithLink(page, "safety@e2e.test");
    check("where it is required, staff are asked to set it up", new URL(page.url()).pathname === "/admin/mfa", page.url());
    await page.goto(`${web}/admin/safety`);
    check("and can't pass it by", new URL(page.url()).pathname === "/admin/mfa", page.url());
    await page.getByRole("button", { name: "Set up an authenticator" }).click();
    secret = await page.locator("code").innerText();
    await page.getByLabel("Six-digit code").fill(totp(secret));
    await page.getByRole("button", { name: "Verify" }).click();
    await page.waitForURL(/\/admin$/);
    await page.goto(`${web}/admin/safety`);
    check("with it they get in", new URL(page.url()).pathname === "/admin/safety", page.url());
    await context.close();
  } finally {
    psql(`update public.app_config set value = '${before}' where key = 'staff_mfa_required'`);
  }

  // Not required any more, but someone who set it up is still asked. A code
  // can't be used twice, so wait for the next one.
  await sleep(30_000 - (Date.now() % 30_000) + 1000);
  const { context, page } = await visitor();
  await signInWithLink(page, "safety@e2e.test");
  await page.goto(`${web}/admin/safety`);
  check("someone who set it up is still asked", new URL(page.url()).pathname === "/admin/mfa", page.url());
  await page.getByLabel("Six-digit code").fill(totp(secret));
  await page.getByRole("button", { name: "Verify" }).click();
  await page.waitForURL(/\/admin$/);

  // A new phone: the authenticator can be taken off again, with its code.
  await page.goto(`${web}/admin/mfa`);
  await page.getByText("Replace or remove your authenticator").click();
  await sleep(30_000 - (Date.now() % 30_000) + 1000);
  await page.getByLabel("Six-digit code from the current one").fill(totp(secret));
  await page.getByRole("button", { name: "Remove this authenticator" }).click();
  await page.waitForURL(/removed=1/);
  const left = psql(`select count(*) from auth.mfa_factors f join auth.users u on u.id = f.user_id
                     where u.email = 'safety@e2e.test'`);
  check("staff can remove their own authenticator", left === "0", left);
  await page.getByRole("button", { name: "Set up an authenticator" }).waitFor();
  await page.getByRole("link", { name: "Back to the admin tool" }).click();
  await page.waitForURL(/\/admin$/);
  check("and where it is optional there is a way back into the tool", true, null);
  await context.close();
}

const site = psql("select value::text from public.app_config where key = 'site_url'");

try {
  clean();
  psql(`update public.app_config set value = to_jsonb('${web}'::text) where key = 'site_url'`);
  await createStaff("owner@e2e.test", "owner");
  await createStaff("safety@e2e.test", "safety");
  await createStaff("support@e2e.test", "support");
  const data = await world();

  await sharedPage(data);
  escalate(data);
  const officer = await signedIn("safety@e2e.test");
  await incidents(officer.page, data);
  const report = fileReport(data);
  await reportToBan(officer.page, data, report);
  await noShow(officer.page, data);
  await appealAndMembers(officer.page, data);
  await underAge(officer.page, data);
  check("safety pages: nothing blocked by the script policy", officer.blocked.length === 0, officer.blocked);
  await officer.context.close();
  await staff();
  await secondStep();
} finally {
  await browser.close();
  clean();
  psql(`update public.app_config set value = '${site}' where key = 'site_url'`);
}
finish();
