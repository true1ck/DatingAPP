// Identity checks by video call, through a browser: the queue, the selfie, a
// pass, a fail, someone under age, putting a mistake right, and who may see any of it. Run with the
// local stack and the web app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
import { randomUUID } from "node:crypto";
import { chromium } from "playwright";
import { functionEnv, until } from "../lib.mjs";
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
  TINY_JPEG,
  watchPolicy,
  web,
} from "./lib.mjs";

const PHONES = Array.from({ length: 4 }, (_, i) => `9198000000${71 + i}`);
const [OLDEST, YOUNG, WRONG, PLAIN] = PHONES;
const WHOLE_NUMBER = "123412341234";
const browser = await chromium.launch();

async function visitor(options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
  const page = await context.newPage();
  const blocked = options.javaScriptEnabled === false ? [] : await watchPolicy(page);
  return { context, page, blocked };
}

const MINE = `(select id from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")}))`;

function clean() {
  psql(`set storage.allow_delete_query = 'true';
        delete from storage.objects where bucket_id = 'selfies'
          and split_part(name, '/', 1) in (select id::text from ${MINE} as m);`);
  cleanUp(PHONES);
}

/** Someone who took a selfie `hours` ago and waits for the call. */
async function waiting(phone, hours) {
  const id = await member(phone, "onboarding_state = 'phone_verified'");
  const verification = psql(`insert into public.verifications
      (user_id, provider, provider_ref, step, selfie_at, created_at)
    values ('${id}', 'manual', 'e2e-${randomUUID()}', 'call',
      now() - interval '${hours} hours', now() - interval '${hours} hours')
    returning id`).split("\n")[0];
  const stored = await fetch(`${env.API_URL}/storage/v1/object/selfies/${id}/${verification}.jpg`, {
    method: "POST",
    headers: {
      apikey: env.SECRET_KEY,
      authorization: `Bearer ${env.SECRET_KEY}`,
      "content-type": "image/jpeg",
    },
    body: TINY_JPEG,
  });
  if (!stored.ok) throw new Error(`could not store a selfie: ${await stored.text()}`);
  return { id, verification, path: `/admin/verification/${verification}`, phone: `+${phone}` };
}

const row = (who, columns) =>
  psql(`select ${columns} from public.verifications where id = '${who.verification}'`);
const state = (who) =>
  psql(`select coalesce((select onboarding_state::text from public.profiles where id = '${who.id}'), 'erased')`);
const alertText = async (page) => {
  const alert = page.getByRole("main").getByRole("alert").first();
  await alert.waitFor();
  return alert.innerText();
};

/** A date of birth that many years ago, give or take a few months. */
const bornYearsAgo = (years) => `${new Date().getUTCFullYear() - years - 1}-06-15`;

async function queue(page, people) {
  await page.goto(`${web}/admin`);
  const home = await page.getByRole("main").innerText();
  const menu = await page.getByRole("navigation", { name: "Sections" }).getByRole("link").allInnerTexts();
  check(
    "the overview counts who waits for a call",
    /Identity checks/.test(home) && /waiting for a call/.test(home) && menu.includes("Identity checks"),
    [menu, home],
  );
  await page.getByRole("link", { name: "Open the call list" }).click();
  await page.waitForURL(/\/admin\/verification$/);
  await page.getByRole("table").waitFor();
  const rows = await page.getByRole("row").allInnerTexts();
  // Other suites may have left checks of their own: only these are compared.
  const at = people.map((p) => rows.findIndex((text) => text.includes(p.phone)));
  check(
    "longest waiting first",
    at.every((index, i) => index > 0 && (i === 0 || index > at[i - 1])),
    rows,
  );
  check("two days is late", /Late/.test(rows[at[0]]) && !/Late/.test(rows[at[1]]), rows);
  await look(page, "verification-list");
}

async function pass(page, who, staffId) {
  await page.goto(`${web}/admin/verification`);
  await page.getByRole("link", { name: `Open the check for ${who.phone}` }).click();
  await page.waitForURL(new RegExp(who.verification));
  await page.getByRole("heading", { level: 1, name: who.phone }).waitFor();
  const call = await page.getByRole("link", { name: `Call ${who.phone}` }).getAttribute("href");
  check("they can be rung from the page", call === `tel:${who.phone}`, call);
  const selfie = page.getByAltText("Selfie taken in the app");
  await page.waitForLoadState("networkidle");
  check(
    "their selfie shows",
    await selfie.evaluate((img) => img.complete && img.naturalWidth > 0),
    await selfie.getAttribute("src"),
  );
  const picture = await page.request.get(`${web}${who.path}/selfie`);
  const headers = picture.headers();
  check(
    "and nothing may keep it",
    picture.status() === 200 &&
      headers["content-type"] === "image/jpeg" &&
      /no-store/.test(headers["cache-control"] ?? ""),
    [picture.status(), headers],
  );
  const text = await page.getByRole("main").innerText();
  check(
    "the page says what never to do",
    text.includes("Never photograph") && text.includes("Never write down an Aadhaar") &&
      text.includes("Record the missed call below"),
    text,
  );
  await look(page, "verification-call");

  await page.locator("summary", { hasText: "Nobody answered" }).click();
  await page.getByLabel("Note for your colleagues (optional)").fill("Try after six.");
  await page.getByRole("button", { name: "Record the missed call" }).click();
  await page.waitForURL(/done=missed/);
  const after = await page.getByRole("main").innerText();
  check(
    "an unanswered call is noted, and costs them nothing",
    /Not answered 1 time, last/.test(after) && after.includes("Try after six.") &&
      row(who, "status") === "pending",
    [after, row(who, "status")],
  );

  await page.getByLabel("Date of birth on the ID").fill("1996-03-04");
  await page.getByLabel("Kind of ID").selectOption("aadhaar");
  const last4 = page.getByLabel("Last four characters of the ID number");
  await last4.fill(WHOLE_NUMBER);
  await page.getByLabel("The person on the call is the person in the selfie").check();
  await page.getByRole("button", { name: "Pass the check" }).click();
  check(
    "the browser won't send a whole ID number, and says why",
    await last4.evaluate(
      (input) => input.validity.patternMismatch && /last four/.test(input.validationMessage),
    ),
    await last4.evaluate((input) => input.validationMessage),
  );
  // Nor does the server pass one on, for a browser that would.
  await last4.evaluate((input) => {
    input.removeAttribute("pattern");
    input.setCustomValidity("");
  });
  await page.getByRole("button", { name: "Pass the check" }).click();
  const refused = await alertText(page);
  check("and the server refuses it", /only the last four/.test(refused), refused);
  check("nothing was decided", row(who, "status") === "pending", row(who, "status"));

  await last4.fill("12ab");
  await page.getByRole("button", { name: "Pass the check" }).click();
  await page.waitForURL(/done=passed/);
  const notice = await page.getByRole("status").innerText();
  check("passing says so", /Passed/.test(notice), notice);
  check(
    "and records the date of birth, kind of ID and last four only",
    row(who, "status || ':' || doc_kind || ':' || dob || ':' || reviewed_by") ===
      `passed:aadhaar:1996-03-04:${staffId}` &&
      psql(`select doc_last4 from public.private_details where user_id = '${who.id}'`) === "12AB",
    row(who, "status, doc_kind, dob, reviewed_by"),
  );
  check("they are verified", state(who) === "id_verified", state(who));
  check(
    "they leave the list",
    (await page.getByRole("row").filter({ hasText: who.phone }).count()) === 0,
    null,
  );
}

async function underAge(page, who) {
  await page.goto(`${web}${who.path}`);
  const form = page.locator("form").filter({ has: page.getByRole("button", { name: "Pass the check" }) });
  await form.getByLabel("Date of birth on the ID").fill(bornYearsAgo(19));
  const warning = await alertText(page);
  check("a date under age is flagged as it is typed", /under 21/.test(warning), warning);
  await look(page, "verification-under-age");
  // Nothing else is asked for: only the date matters.
  await form.getByRole("button", { name: "Pass the check" }).click();
  await page.getByText("That date of birth makes them").waitFor();
  check("it takes a second, deliberate tick", row(who, "status") === "pending", row(who, "status"));
  await form.getByLabel("Close this account: they are under 21").check();
  await form.getByRole("button", { name: "Pass the check" }).click();
  await page.waitForURL(/done=removed/);
  const notice = await page.getByRole("status").innerText();
  check("the account is closed, not verified", /Under age/.test(notice), notice);
  check("and can't be used", ["deleted", "erased"].includes(state(who)), state(who));
  const queued = psql(`select count(*) from public.access_changes
      where user_id = '${who.id}' and action = 'erase_underage'`);
  check("its erasure is under way", queued === "1" || state(who) === "erased", queued);
}

async function fail(page, who) {
  await page.goto(`${web}${who.path}`);
  await page.getByText("Fail this check").click();
  await page.getByLabel("Why it failed").fill("The face on the call is someone else.");
  await page.getByLabel("The person on the call is not the person in the selfie").check();
  await page.getByRole("button", { name: "Fail the check" }).click();
  await page.waitForURL(/done=failed/);
  check(
    "a fail records why",
    row(who, "status || ':' || failure_reason || ':' || review_note") ===
      "failed:face_mismatch:The face on the call is someone else.",
    row(who, "status, failure_reason, review_note"),
  );
  check("and leaves them unverified", state(who) === "phone_verified", state(who));
}

/** A page left open after a colleague decided, then the same without scripts. */
async function staleAndPlain(page, context, who) {
  await page.goto(`${web}${who.path}`);
  psql(`update public.verifications set status = 'failed', completed_at = now()
        where id = '${who.verification}'`);
  await page.getByText("Fail this check").click();
  await page.getByLabel("Why it failed").fill("Deciding after someone else did.");
  await page.getByRole("button", { name: "Fail the check" }).click();
  const text = await alertText(page);
  check("a check already decided can't be decided again", /isn't waiting/.test(text), text);
  await page.goto(`${web}${who.path}`);
  const gone = await page.getByRole("main").innerText();
  check("opening it again says so", /isn't waiting/.test(gone), gone);
  const picture = await page.request.get(`${web}${who.path}/selfie`);
  check("and its selfie is no longer shown", picture.status() === 404, picture.status());

  psql(`update public.verifications set status = 'pending', step = 'call', completed_at = null
        where id = '${who.verification}'`);
  const plain = await visitor({ javaScriptEnabled: false });
  await plain.context.addCookies(await context.cookies());
  await plain.page.goto(`${web}${who.path}`);
  await plain.page.getByLabel("Date of birth on the ID").fill("1990-01-31");
  await plain.page.getByLabel("Kind of ID").selectOption("passport");
  await plain.page.getByLabel("Last four characters of the ID number").fill("9876");
  await plain.page.getByLabel("The person on the call is the person in the selfie").check();
  await plain.page.getByRole("button", { name: "Pass the check" }).click();
  await plain.page.waitForURL(/done=passed/);
  check("a check can be recorded without scripts", row(who, "status") === "passed", row(who, "status"));
  await plain.context.close();
}

/** A typo made on the call is put right from the member's page. */
async function correct(page, who) {
  const open = async () => {
    await page.goto(`${web}/admin/members/${who.id}?identity=1`);
    await page.getByText("Correct a mistake", { exact: true }).click();
    await page.getByLabel("What was wrong").fill("A typo made on the call.");
  };
  const save = () => page.getByRole("button", { name: "Save the correction" }).click();
  await open();
  await page.getByLabel("Date of birth on the ID").fill(bornYearsAgo(19));
  await save();
  await page.getByText("That date makes them under 21").waitFor();
  check("a correction can't make someone under age", true);
  check("and there is a way to close the account for it, with its own tick",
    (await page.getByText("Close the account as under age", { exact: true }).count()) === 1 &&
      (await page.getByLabel(/^I have checked: they are under/).count()) === 1, null);
  const record = () => psql(`select p.birth_date::text || '|' || coalesce(d.legal_name, '')
    from public.profiles p join public.private_details d on d.user_id = p.id where p.id = '${who.id}'`);
  await open();
  await page.getByLabel("Date of birth on the ID").fill("1996-04-03");
  await save();
  await page.waitForURL(/done=identity_corrected/);
  check("a mistyped date is corrected with no name to type", record() === "1996-04-03|", record());
  await open();
  await page.getByLabel(/^Name on the ID/).fill("Oldest Corrected");
  await save();
  await page.waitForURL(/done=identity_corrected/);
  check("and the name on the ID can be added",
    record() === "1996-04-03|Oldest Corrected", record());
}

/** The owner lifts an under-age refusal made in error. */
async function unblock(safetyPage, who) {
  await safetyPage.goto(`${web}/admin/safety/bans`);
  check("only the owner may lift an under-age block",
    (await safetyPage.getByText("refused as under 21 by mistake").count()) === 0);
  // The removal is what blocks the number, so it has to have run. The sign-in
  // service can't load an account made straight in SQL until these are filled.
  psql(`update auth.users set confirmation_token = '', recovery_token = '',
          email_change_token_new = '', email_change = '', created_at = now(), updated_at = now()
          where id = '${who.id}';
        update public.access_changes set claimed_at = null where user_id = '${who.id}'`);
  await fetch(`${env.API_URL}/functions/v1/member-access`, {
    method: "POST",
    headers: { "x-cron-secret": functionEnv().CRON_SECRET },
  });
  const blocks = () =>
    Number(psql("select count(*) from public.blocked_phones where reason = 'underage'"));
  const removed = await until(
    () => psql(`select count(*) from public.private_details where user_id = '${who.id}'`) === "0", 30);
  const before = blocks();
  check("the refused account is gone and its number blocked", removed && before > 0, before);

  const { context, page, blocked } = await visitor();
  await signInWithLink(page, "owner@e2e.test");
  const lift = async () => {
    await page.goto(`${web}/admin/safety/bans`);
    await page.getByText("Someone was refused as under 21 by mistake").click();
    await page.getByLabel("Their mobile number").fill(who.phone);
    await page.getByLabel("How you know it was a mistake").fill("Saw the passport on a call: they are 29.");
    await page.getByRole("button", { name: "Lift the block" }).click();
  };
  await lift();
  await page.waitForURL(/done=unblocked/);
  check("the owner lifts the block", blocks() === before - 1, blocks());
  await lift();
  await page.getByText("That number has no under-age block.").waitFor();
  check("and is told when there is none to lift", true);
  check("unblocking: nothing blocked by the script policy", blocked.length === 0, blocked);
  await context.close();
}

async function others(who) {
  for (const [email, label] of [["matcher@e2e.test", "a reviewer"], ["support@e2e.test", "support staff"]]) {
    const { context, page } = await visitor();
    await signInWithLink(page, email);
    const menu = await page.getByRole("navigation", { name: "Sections" }).getByRole("link").allInnerTexts();
    check(`${label} has no identity checks`, !menu.includes("Identity checks"), menu);
    for (const path of ["/admin/verification", who.path]) {
      await page.goto(`${web}${path}`);
      const url = new URL(page.url());
      check(`${label} is turned away from ${path}`, url.pathname === "/admin" && url.searchParams.has("denied"), url.href);
    }
    const picture = await page.request.get(`${web}${who.path}/selfie`);
    check(
      `${label} can't fetch a selfie`,
      !(picture.headers()["content-type"] ?? "").startsWith("image/"),
      picture.url(),
    );
    await context.close();
  }
  const { context, page } = await visitor();
  const picture = await page.request.get(`${web}${who.path}/selfie`);
  check("signed out, a selfie asks for sign-in", new URL(picture.url()).pathname === "/login", picture.url());
  await context.close();
}

try {
  clean();
  const staffId = await createStaff("safety@e2e.test", "safety");
  await createStaff("matcher@e2e.test", "reviewer");
  await createStaff("support@e2e.test", "support");
  await createStaff("owner@e2e.test", "owner");
  const oldest = await waiting(OLDEST, 72);
  const young = await waiting(YOUNG, 5);
  const wrong = await waiting(WRONG, 2);
  const plain = await waiting(PLAIN, 1);

  const { context, page, blocked } = await visitor();
  await signInWithLink(page, "safety@e2e.test");
  await queue(page, [oldest, young, wrong, plain]);
  await others(oldest);
  await pass(page, oldest, staffId);
  await underAge(page, young);
  await fail(page, wrong);
  await staleAndPlain(page, context, plain);
  await correct(page, oldest);
  await unblock(page, young);
  check("identity checks: nothing blocked by the script policy", blocked.length === 0, blocked);
  await context.close();
} finally {
  await browser.close();
  clean();
}
finish();
