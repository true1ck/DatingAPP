// Every page of the web app: public pages, what each role may open, the script
// policy, accessibility and narrow screens.
// Run with the local stack and the web app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
import AxeBuilder from "@axe-core/playwright";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright";
import { smsCode, startFakes } from "../lib.mjs";
import {
  check,
  cleanUp,
  createPhoneUser,
  createStaff,
  createUser,
  finish,
  proposedPair,
  psql,
  signInWithLink,
  stackConfig,
  submittedProfile,
  totp,
  watchPolicy,
  web,
} from "./lib.mjs";

const PHONES = ["919800000046", "919800000047", "919800000048", "919800000049"];
// Deleting an account: one number with a member behind it and one with nobody.
const LEAVER = "919800000075";
const UNKNOWN = "919800000076";
const SOME_ID = "00000000-0000-4000-8000-000000000001";
const shots = process.env.SHOTS;
if (shots) mkdirSync(shots, { recursive: true });

const browser = await chromium.launch();

/** A fresh visitor: no cookies, its own record of what the policy blocked. */
async function visitor(options = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, ...options });
  const page = await context.newPage();
  const blocked = options.javaScriptEnabled === false ? [] : await watchPolicy(page);
  return { context, page, blocked };
}

async function accessible(page, name) {
  const { violations } = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"])
    .analyze();
  check(
    `${name}: no accessibility violations`,
    violations.length === 0,
    violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(" ")).slice(0, 4).join(", ")}`),
  );
}

/** Nothing sticks out sideways on a phone. */
async function fits(page, name) {
  const size = page.viewportSize();
  await page.setViewportSize({ width: 360, height: 780 });
  const extra = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  );
  check(`${name}: fits a 360px screen`, extra <= 0, extra);
  await page.setViewportSize(size);
}

async function screenshots(page, name) {
  if (!shots) return;
  const size = page.viewportSize();
  for (const [width, height] of [[360, 780], [768, 1024], [1280, 900]]) {
    await page.setViewportSize({ width, height });
    await page.screenshot({ path: `${shots}/${name}-${width}.png`, fullPage: true });
  }
  await page.setViewportSize(size);
}

async function look(page, name) {
  await page.waitForLoadState("networkidle");
  const headings = await page.getByRole("heading", { level: 1 }).count();
  check(`${name}: one main heading`, headings === 1, headings);
  await accessible(page, name);
  await fits(page, name);
  await screenshots(page, name);
}

async function publicPages() {
  const { context, page, blocked } = await visitor();
  const pages = [
    ["home", "/"],
    ["privacy", "/privacy"],
    ["terms", "/terms"],
    ["refunds", "/refunds"],
    ["community-rules", "/community-rules"],
    ["delete-account", "/delete-account"],
    ["safety", "/safety"],
    ["child-safety", "/child-safety"],
    ["contact", "/contact"],
    ["download", "/download"],
    ["cafes", "/cafes"],
    ["verified", "/verified"],
    ["intro-link", `/intro/${SOME_ID}`],
    ["date-link", `/d/${SOME_ID}`],
    ["code-good", "/i/e2ecode1"],
    ["code-bad", "/i/NOSUCHCODE"],
    ["not-found", "/nothing/here", 404],
    ["login", "/login"],
    ["no-access", "/no-access"],
  ];
  for (const [name, path, status = 200] of pages) {
    const response = await page.goto(`${web}${path}`);
    check(`${name}: answers ${status}`, response.status() === status, response.status());
    await look(page, name);
  }
  check("public pages set no cookies", (await context.cookies()).length === 0, await context.cookies());
  check("public pages: nothing blocked by the script policy", blocked.length === 0, blocked);

  await page.goto(`${web}/privacy`);
  const weights = await page.locator(".prose h3").evaluateAll((all) =>
    all.map((h) => Number(getComputedStyle(h).fontWeight)),
  );
  check("the privacy notice's subheadings look like headings",
    weights.length > 0 && weights.every((w) => w >= 600), weights);

  // The policy and its notice say what the settings say, not a host of their own.
  const hosting = psql(`select value from public.app_config where key = 'legal_hosting'`);
  psql(`update public.app_config set value = '"a host named by this check"'
        where key = 'legal_hosting'`);
  try {
    await page.goto(`${web}/privacy`);
    const policy = await page.getByRole("main").innerText();
    check("the policy and the notice both name the host the settings do",
      policy.split("Hosting: a host named by this check").length === 3, policy);
    check("and nobody the server was not set up to use",
      !/Mumbai|Supabase|MSG91/.test(policy) && !/\{\{/.test(policy), policy);
  } finally {
    psql(`update public.app_config set value = '${hosting.replaceAll("'", "''")}'
          where key = 'legal_hosting'`);
  }

  await page.goto(`${web}/`);
  const home = await page.getByRole("main").innerText();
  check("the home page names the open cities", /Open now in Bengaluru/.test(home), home);
  check("and says what it costs", /Free at present\./.test(home), home);
  // With the date pass switched on, the legal texts say the price too.
  const switched = psql(`select value from public.app_config where key = 'payments_enabled'`);
  const keys = psql(`select value from public.app_config where key = 'payments_keys_present'`);
  psql(`update public.app_config set value = 'true'
        where key in ('payments_enabled', 'payments_keys_present')`);
  try {
    for (const path of ["/", "/terms", "/refunds"]) {
      await page.goto(`${web}${path}`);
      const text = await page.getByRole("main").innerText();
      check(`${path} says the pass costs ₹399 and women aren't charged`,
        /₹399/.test(text) && /[Ww]omen are not charged/.test(text) && !/free at present/i.test(text),
        text.slice(0, 600));
    }
  } finally {
    psql(`update public.app_config set value = '${switched}' where key = 'payments_enabled';
          update public.app_config set value = '${keys}' where key = 'payments_keys_present'`);
  }
  await page.goto(`${web}/`);
  await page.getByRole("navigation", { name: "Legal" })
    .getByRole("link", { name: "For cafés and hosts" }).click();
  await page.waitForURL(/\/cafes$/);
  const forHosts = await page.getByRole("main").innerText();
  check("a café can find how to take part and whom to write to",
    /both first names, the time/.test(forHosts) &&
      (await page.getByRole("main").getByRole("link", { name: /^(Write to|Contact) us$/ }).count()) === 1,
    forHosts);

  // Public pages follow the phone's theme; check the dark one too.
  const dark = await visitor({ colorScheme: "dark" });
  for (const [name, path] of [["home", "/"], ["safety", "/safety"], ["code", "/i/E2ECODE1"]]) {
    await dark.page.goto(`${web}${path}`);
    await dark.page.waitForLoadState("networkidle");
    await accessible(dark.page, `${name} (dark)`);
    await screenshots(dark.page, `dark-${name}`);
  }
  await dark.context.close();

  // Scripts run at all under the policy: the copy button only appears if so.
  await page.goto(`${web}/i/E2ECODE1`);
  await page.getByRole("button", { name: "Copy code" }).waitFor({ timeout: 5000 });
  const main = () => page.getByRole("main").innerText();
  const good = await main();
  check("a good code is shown with its city", good.includes("E2ECODE1") && /Bengaluru/.test(good), good);
  const open = await page.getByRole("link", { name: "I have the app: open it" }).getAttribute("href");
  check("and opens the app for someone who has it", open === "mila:///i/E2ECODE1", open);
  check("a stranger is told what Mila is and who is asking",
    /dating app/.test(good) && good.includes("E2E Cafe invites you"), good);
  const preview = await page.locator('meta[property="og:title"]').getAttribute("content");
  check("and so is the link's preview", preview === "E2E Cafe invites you to Mila", preview);
  await page.goto(`${web}/e/E2EEVENT1`);
  const invite = await main();
  check("an event code names the event, the day and the place",
    invite.includes("E2E Morning Run") && /\d{1,2}:\d{2} [AP]M · /.test(invite), invite);
  await page.getByRole("main").getByRole("link", { name: "Get the app" }).click();
  await page.waitForURL(/\/download\?code=E2EEVENT1/);
  check("the code is carried to the download page", (await main()).includes("E2EEVENT1"), await main());

  const answers = [];
  for (const code of ["NOSUCHCODE", "E2ECODE2", "%3Cscript%3E"]) {
    await page.goto(`${web}/i/${code}`);
    answers.push(await main());
  }
  check("every bad code reads the same", new Set(answers).size === 1, answers);

  const first = await page.request.get(`${web}/`);
  const second = await page.request.get(`${web}/`);
  const policy = first.headers()["content-security-policy"] ?? "";
  check(
    "pages carry a script policy with a fresh nonce",
    /script-src 'self' 'nonce-[^']+' 'strict-dynamic';/.test(policy) &&
      policy !== second.headers()["content-security-policy"],
    policy,
  );
  check("and can't be framed", first.headers()["x-frame-options"] === "DENY", first.headers());
  const headers = (await page.request.get(`${web}/i/E2ECODE1`)).headers();
  check(
    "a code stays out of referrers and search",
    headers["referrer-policy"] === "no-referrer" && /noindex/.test(headers["x-robots-tag"] ?? ""),
    headers,
  );

  await page.goto(`${web}/`);
  for (const [name, selector, attribute] of [
    ["the link preview image", 'meta[property="og:image"]', "content"],
    ["the tab icon", 'link[rel="icon"]', "href"],
  ]) {
    // The preview's address is the public one, which may not be this server's.
    const address = new URL(await page.locator(selector).first().getAttribute(attribute), web);
    const image = await page.request.get(new URL(address.pathname + address.search, web).href);
    check(`${name} loads`, image.status() === 200 && image.headers()["content-type"] === "image/png", address.href);
  }

  const health = await page.request.get(`${web}/healthz`);
  check("the health check reads the database", health.status() === 200, await health.text());
  const robots = await (await page.request.get(`${web}/robots.txt`)).text();
  check("robots keeps the tools out of search", /Disallow: \/admin/.test(robots), robots);
  const sitemap = await (await page.request.get(`${web}/sitemap.xml`)).text();
  check(
    "the sitemap lists the public pages",
    ["privacy", "terms", "refunds", "community-rules", "delete-account", "cafes"].every((page) =>
      sitemap.includes(`/${page}</loc>`),
    ),
    sitemap,
  );
  for (const file of ["assetlinks.json", "apple-app-site-association"]) {
    const response = await page.request.get(`${web}/.well-known/${file}`, { maxRedirects: 0 });
    const body = await response.text();
    // Unset in CI: 404. With the settings present, JSON.
    const ok =
      response.status() === 404 ||
      (response.status() === 200 && /application\/json/.test(response.headers()["content-type"]));
    check(`${file} is missing or JSON`, ok, { status: response.status(), body });
  }

  for (const path of [
    "/admin", "/admin/review", "/admin/matches", "/admin/matches/introduce", "/admin/venues",
    "/admin/mfa", "/admin/verification", "/admin/payments", "/admin/feedback", "/admin/service",
    "/admin/fairness", "/partner", "/home",
  ]) {
    await page.goto(`${web}${path}`);
    const at = new URL(page.url()).pathname;
    check(`signed out, ${path} goes to login`, at === "/login", at);
  }
  await page.goto(`${web}/auth/callback?code=nonsense`);
  check("a bad sign-in link says so", /didn't work/.test(await page.getByRole("main").innerText()), page.url());
  await context.close();
}

/** Deleting an account without the app, as the app stores ask. */
async function deleteAccount() {
  // The code is texted to the stand-in, as it would be on a real install.
  await startFakes();
  psql("delete from public.sms_sends");
  const id = await createPhoneUser(LEAVER);
  psql(`update public.profiles set first_name = 'Lata', gender = 'woman', city_code = 'blr',
          birth_date = date '1996-01-01', onboarding_state = 'active' where id = '${id}'`);
  const { context, page, blocked } = await visitor();
  await page.goto(`${web}/delete-account`);
  await page.waitForLoadState("networkidle");
  const number = page.getByLabel(/Mobile number you signed up with/);
  const send = page.getByRole("button", { name: "Send me a code" });
  // Empty, it takes no room; it is still the one place a problem is said.
  const alert = page.locator("#delete-problem");
  const step = (name) => page.getByRole("heading", { level: 2, name });
  await number.fill("12345");
  await send.click();
  await alert.waitFor();
  check("a number that isn't one is refused", /10 digit/.test(await alert.innerText()), await alert.innerText());

  // A number with no account is not told apart, however soon it is asked again.
  const toAuth = [];
  page.on("request", (request) => {
    if (request.url().includes("/auth/v1/otp")) toAuth.push(request.url());
  });
  const again = page.getByRole("button", { name: "Use another number" });
  // The answer is read on its way through: once the page has moved on, the
  // browser no longer always has it.
  const answers = [];
  await page.route("**/delete-account/code", async (route) => {
    const response = await route.fetch();
    answers.push([response.status(), await response.text()]);
    await route.fulfill({ response });
  });
  const asked = async (digits) => {
    await number.fill(digits);
    await send.click();
    await step("Enter the code").waitFor();
    return [...answers.at(-1), await alert.innerText()].join("|");
  };
  const stranger = [await asked(UNKNOWN.slice(2))];
  const help = page.getByRole("status").filter({ hasText: "No code yet?" });
  check("nothing about a missing code yet", (await help.count()) === 0);
  await help.waitFor({ timeout: 45_000 }).catch(() => {});
  check("after a while, everyone is told what to do if none came",
    /Try again later, or write to /.test(await help.innerText().catch(() => "")));
  await again.click();
  stranger.push(await asked(UNKNOWN.slice(2)));
  await again.click();
  const member = [await asked(`${LEAVER.slice(2, 7)} ${LEAVER.slice(7)}`)];
  await again.click();
  member.push(await asked(LEAVER.slice(2)));
  await page.unroute("**/delete-account/code");
  check("every number was answered once", answers.length === 4, answers);
  check("a number with no account reads the same", stranger.join() === member.join(), { stranger, member });
  check("the browser never asks Auth for a code itself", toAuth.length === 0, toAuth);
  const code = page.getByLabel("Code from the text message");
  const sent = await smsCode(`+${LEAVER}`);
  await code.fill(sent === "000000" ? "111111" : "000000");
  await page.getByRole("button", { name: "Continue" }).click();
  await alert.filter({ hasText: /wrong/ }).waitFor();
  await code.fill(sent);
  await page.getByRole("button", { name: "Continue" }).click();
  await step("Delete your account").waitFor();
  await accessible(page, "delete-account-confirm");
  await fits(page, "delete-account-confirm");

  const word = page.getByLabel("Type DELETE to confirm");
  const state = () => psql(`select onboarding_state from public.profiles where id = '${id}'`);
  await word.fill("delete");
  await page.getByRole("button", { name: "Delete my account" }).click();
  await alert.filter({ hasText: /capitals/ }).waitFor();
  check("the word has to be typed as asked", state() === "active", state());
  await word.fill("DELETE");
  await page.getByRole("button", { name: "Delete my account" }).click();
  await step("Your account is closed").waitFor();
  check("the account is closed and waits to be erased", state() === "deleted", state());
  const stored = await page.evaluate(() => localStorage.length + sessionStorage.length);
  check(
    "nothing of the sign-in is kept in the browser",
    stored === 0 && (await context.cookies()).length === 0,
    { stored, cookies: await context.cookies() },
  );
  // The wrong code above is meant to be refused by the API.
  check("account deletion: nothing blocked by the script policy", blocked.length === 0, blocked);
  await context.close();
}

const menuLinks = (page) =>
  page.getByRole("navigation", { name: "Sections" }).getByRole("link").allInnerTexts();

async function owner() {
  const { context, page, blocked } = await visitor();
  await signInWithLink(page, "owner@e2e.test");
  check("an owner lands on /admin", new URL(page.url()).pathname === "/admin", page.url());
  const menu = await menuLinks(page);
  check(
    "with every section",
    menu.join() ===
      "Overview,Safety,Identity checks,Support,Members,Waiting list,Payments,Match review,Profile review," +
        "Edits and flags,Events,Venues,Partners,Numbers,Fairness,Date feedback,Service levels," +
        "Data requests,Breach notice,Settings,Staff,Two-step sign-in",
    menu,
  );
  const cookies = await context.cookies();
  check(
    "the session cookie is out of reach of scripts",
    cookies.length > 0 && cookies.every((c) => c.httpOnly && c.sameSite === "Lax"),
    cookies.map((c) => [c.name, c.httpOnly, c.sameSite]),
  );
  await look(page, "admin-overview");
  for (const [path, name] of [["/admin/fairness", "admin-fairness"], ["/admin/service", "admin-service"],
    ["/admin/feedback", "admin-feedback"], ["/admin/feedback?show=concerns", "admin-concerns"]]) {
    await page.goto(`${web}${path}`);
    await look(page, name);
  }
  await page.goto(`${web}/admin/safety/appeals`);
  check("an address with no record behind it says so, menu and all",
    (await page.getByRole("heading", { name: "Page not found" }).isVisible()) &&
      (await menuLinks(page)).length > 0, page.url());
  await page.goto(`${web}/admin`);
  const cached = (await page.request.get(`${web}/admin`)).headers()["cache-control"];
  check("admin pages are never cached", /no-store/.test(cached ?? ""), cached);

  const alert = page.getByRole("listitem").filter({ hasText: "A check alert from the browser tests." });
  await alert.getByRole("button", { name: "Acknowledge" }).click();
  await alert.getByText(/· acknowledged/).waitFor();
  const acked = psql("select count(*) from public.ops_alerts where dedupe_key = 'e2e-web-1' and acked_at is not null");
  check("an alert can be acknowledged", acked === "1", acked);

  await page.keyboard.press("Tab");
  await page.goto(`${web}/admin/review`);
  await page.keyboard.press("Tab");
  const focused = await page.evaluate(() => document.activeElement?.textContent);
  check("the keyboard starts at 'skip to content'", focused === "Skip to content", focused);
  await page
    .getByRole("navigation", { name: "Waiting profiles" })
    .getByRole("link", { name: /Nandita,/ })
    .click();
  await page.waitForURL(/id=/);
  const why = page.getByLabel(/What needs to change/);
  await why.fill("Nearly there.");
  await page.getByRole("button", { name: "Face not clear" }).click();
  const filled = await why.inputValue();
  check("a ready-made reason is added to what was typed",
    filled.startsWith("Nearly there. ") && /face is clear/.test(filled), filled);
  await look(page, "admin-review");

  await page.goto(`${web}/admin/edits`);
  await look(page, "admin-edits");
  const note = page.getByRole("article").filter({ hasText: "about monsoons" });
  const words = await note.innerText();
  check("a held note is shown in full", words.includes("Your answer about monsoons made me smile."), words);
  const unseen = page.getByRole("article").filter({ hasText: /Devika, \d+ · Chat message/ });
  check("an item says who it is from and how close they are to the safety team",
    /refused in the last 30 days/.test(await unseen.innerText()), await unseen.innerText());
  const disabled = await unseen.getByRole("button", { name: "Approve" }).isDisabled();
  check("what can't be shown can't be approved", disabled, disabled);
  await note.getByRole("button", { name: "Approve" }).click();
  await note.waitFor({ state: "detached" });
  const moderation = psql(`select r.note_moderation from public.intro_responses r
                           where r.note like 'Your answer about monsoons%'`);
  check("approving the note approves it", moderation === "approved", moderation);

  await page.goto(`${web}/admin/matches`);
  await look(page, "admin-matches");
  const card = page.getByRole("article").filter({ hasText: "Meera" });
  await card.getByText("Compare profiles").click();
  await look(page, "admin-matches-open");
  await card.getByRole("link", { name: "Full profiles side by side" }).click();
  await page.waitForURL(/\/admin\/matches\/pair\//);
  await look(page, "admin-matches-pair");
  check("the whole profiles are compared",
    (await page.getByRole("columnheader", { name: "Meera" }).count()) >= 1, page.url());
  await page.goto(`${web}/admin/matches`);

  // An edit that hasn't been saved isn't lost to a stray click.
  await card.getByLabel(/Note Meera/).fill("Half a thought");
  const asked = new Promise((resolve) =>
    page.once("dialog", (dialog) => dialog.dismiss().then(() => resolve(dialog.message()))),
  );
  await page.getByRole("navigation", { name: "Sections" }).getByRole("link", { name: "Overview" }).click();
  check("leaving with an unsaved note asks first", /without saving/.test(await asked), null);
  check("and stays", new URL(page.url()).pathname === "/admin/matches", page.url());

  // Keyboard only: tab from the note to Approve and press it.
  await card.getByLabel(/Note Meera/).fill("You both cook on Sundays.");
  for (let i = 0; i < 6; i++) {
    await page.keyboard.press("Tab");
    const name = await page.evaluate(() => document.activeElement?.textContent);
    if (name === "Approve") break;
  }
  await page.keyboard.press("Enter");
  await page.getByRole("heading", { name: /approved/ }).waitFor();

  const status = () => psql("select string_agg(distinct i.status::text, ',') from public.introductions i join public.match_runs r on r.id = i.run_id where r.params ->> 'e2e' = 'web'");
  await page.getByRole("link", { name: "Send approved now" }).click();
  const dialog = page.getByRole("dialog");
  await dialog.waitFor();
  check("sending asks first", /can't be undone/.test(await dialog.innerText()), await dialog.innerText());
  await accessible(page, "send-dialog");
  await screenshots(page, "admin-send-dialog");
  await page.keyboard.press("Escape");
  await dialog.waitFor({ state: "hidden" });
  check("and Escape cancels", status() === "approved", status());
  check("admin pages: nothing blocked by the script policy", blocked.length === 0, blocked);

  // Without scripts the question is asked on the page instead.
  const plain = await visitor({ javaScriptEnabled: false });
  await plain.context.addCookies(await context.cookies());
  await plain.page.goto(`${web}/admin/matches`);
  await plain.page.getByRole("link", { name: "Send approved now" }).click();
  await plain.page.waitForURL(/confirm=send/);
  const question = await plain.page.getByRole("button", { name: "Yes, send" }).isVisible();
  check("without scripts, sending still asks first", question && status() === "approved", status());
  await plain.context.close();
  await context.close();
}

async function support() {
  const { context, page } = await visitor();
  await signInWithLink(page, "support@e2e.test");
  const menu = await menuLinks(page);
  check(
    "support staff see the inbox, members, payments, numbers and data requests",
    menu.join() ===
      "Overview,Support,Members,Waiting list,Payments,Numbers,Fairness,Service levels,Data requests," +
        "Two-step sign-in",
    menu,
  );
  await look(page, "admin-overview-support");
  for (const path of ["/admin/review", "/admin/edits", "/admin/matches", "/admin/matches/introduce", "/admin/venues", "/admin/venues/new", "/admin/safety", "/admin/safety/bans", "/admin/staff", "/admin/breach", "/admin/verification", "/admin/events", "/admin/config", "/admin/feedback"]) {
    await page.goto(`${web}${path}`);
    const url = new URL(page.url());
    check(`and are turned away from ${path}`, url.pathname === "/admin" && url.searchParams.has("denied"), url.href);
  }
  const alert = await page.getByRole("main").getByRole("alert").innerText();
  check("with a plain reason", /can't open that page/.test(alert), alert);
  await page.goto(`${web}/admin/nothing/here`);
  check("a wrong staff address stays inside the staff pages",
    (await page.getByRole("heading", { name: "Page not found" }).isVisible()) &&
      (await menuLinks(page)).length > 0, page.url());
  await page.goto(`${web}/partner`);
  check("and have no partner area", new URL(page.url()).pathname === "/no-access", page.url());
  check("told it is for partners, with the way back",
    (await page.getByRole("link", { name: "Go to the admin tool" }).count()) === 1, page.url());
  await context.close();
}

async function partner() {
  const { context, page, blocked } = await visitor();
  await signInWithLink(page, "cafe@e2e.test");
  check("a partner lands on /partner", new URL(page.url()).pathname === "/partner", page.url());
  await look(page, "partner-overview");
  for (const path of ["/admin", "/admin/review", "/admin/edits", "/admin/matches", "/admin/venues", "/admin/mfa", "/admin/safety", "/admin/members", "/admin/staff", "/admin/verification", "/admin/payments", "/admin/support", "/admin/numbers", "/admin/data-requests", "/admin/config", "/admin/feedback", "/admin/service", "/admin/fairness"]) {
    await page.goto(`${web}${path}`);
    const at = new URL(page.url()).pathname;
    check(`a partner can't open ${path}`, at === "/no-access", at);
  }
  check("told it is for staff, with the way back",
    (await page.getByRole("link", { name: "Go to your partner pages" }).count()) === 1, page.url());
  check("partner pages: nothing blocked by the script policy", blocked.length === 0, blocked);
  await context.close();
}

async function both() {
  const { context, page } = await visitor();
  await signInWithLink(page, "both@e2e.test");
  check("someone with both roles chooses", new URL(page.url()).pathname === "/home", page.url());
  await look(page, "home-choice");
  await page.getByRole("link", { name: "Admin tool" }).click();
  await page.waitForURL(/\/admin$/);
  await page.goto(`${web}/home`);
  await page.getByRole("link", { name: /Partner dashboard/ }).click();
  await page.waitForURL(/\/partner$/);
  await page.getByRole("button", { name: "Sign out" }).click();
  await page.waitForURL(/\/login/);
  await page.goto(`${web}/home`);
  check("signing out ends the session", new URL(page.url()).pathname === "/login", page.url());
  await context.close();
}

async function secondFactor() {
  // Only where the sign-in service allows authenticator apps.
  if (!/\[auth\.mfa\.totp\][^[]*?\nverify_enabled\s*=\s*true/.test(stackConfig)) {
    console.log("skip second factor: authenticator codes are off in supabase/config.toml");
    return;
  }
  const { context, page, blocked } = await visitor();
  await signInWithLink(page, "second@e2e.test");
  await page.goto(`${web}/admin/mfa`);
  await look(page, "admin-mfa");
  await page.getByRole("button", { name: "Set up an authenticator" }).click();
  const secret = await page.locator("code").innerText();
  const loaded = await page
    .getByAltText("QR code for your authenticator app")
    .evaluate((img) => img.complete && img.naturalWidth > 0);
  check("setting up shows a QR code and its key", loaded && secret.length >= 16, { loaded });
  await accessible(page, "admin-mfa-setup");
  await screenshots(page, "admin-mfa-setup");

  const code = totp(secret);
  const wrong = String((Number(code) + 500000) % 1000000).padStart(6, "0");
  await page.getByLabel("Six-digit code").fill(wrong);
  await page.getByRole("button", { name: "Verify" }).click();
  await page.getByRole("main").getByRole("alert").waitFor();
  check("a wrong code is refused", new URL(page.url()).pathname === "/admin/mfa", page.url());
  await page.getByLabel("Six-digit code").fill(totp(secret));
  await page.getByRole("button", { name: "Verify" }).click();
  await page.waitForURL(/\/admin$/);
  await page.goto(`${web}/admin/mfa`);
  const after = await page.getByRole("main").innerText();
  check("the right code passes the second step", /has passed/.test(after), after);
  check("second step: nothing blocked by the script policy", blocked.length === 0, blocked);
  await context.close();
}

// A fresh stack has no city open; codes only work in an open one.
const wasOpen = psql("select is_open from public.cities where code = 'blr'");

// The event and its place don't go with their partner.
const dropEvent = () =>
  psql(`delete from public.partner_codes where code = 'E2EEVENT1';
        delete from public.events where title = 'E2E Morning Run';
        delete from public.venues where name = 'E2E Web Corner';`);

try {
  dropEvent();
  cleanUp([...PHONES, LEAVER, UNKNOWN]);
  psql("update public.cities set is_open = true where code = 'blr'");
  psql(`insert into public.ops_alerts (kind, severity, dedupe_key, text)
        values ('e2e', 'warn', 'e2e-web-1', 'A check alert from the browser tests.')`);
  await createStaff("owner@e2e.test", "owner");
  await createStaff("support@e2e.test", "support");
  await createStaff("second@e2e.test", "reviewer");
  const host = await createUser("cafe@e2e.test");
  const dual = await createStaff("both@e2e.test", "analyst");
  psql(`with p as (
          insert into public.partners (name, kind, city_code, contact_email)
          values ('E2E Cafe', 'cafe', 'blr', 'cafe@e2e.test') returning id)
        insert into public.partner_users (user_id, partner_id)
        select u, id from p, unnest(array['${host}', '${dual}']::uuid[]) as u;
        insert into public.partner_codes (code, partner_id, is_active)
        select c.code, p.id, c.active
        from public.partners p, (values ('E2ECODE1', true), ('E2ECODE2', false)) as c(code, active)
        where p.contact_email = 'cafe@e2e.test';
        update public.partners set vetted_at = now(), vetting = '{"video_call": true,
          "two_references": true, "venue_permission": true, "code_of_conduct": true}'
        where contact_email = 'cafe@e2e.test';
        with v as (
          insert into public.venues (name, city_code, area_id, address)
          select 'E2E Web Corner', 'blr', a.id, '1 Test Road' from public.areas a
          where a.city_code = 'blr' order by a.name limit 1
          returning id),
        e as (
          insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
            capacity, submitted_at, approved_at)
          select p.id, 'blr', v.id, 'E2E Morning Run', now() + interval '3 days',
            now() + interval '3 days 2 hours', 10, now(), now()
          from public.partners p, v where p.contact_email = 'cafe@e2e.test'
          returning id, partner_id)
        insert into public.partner_codes (code, partner_id, event_id)
        select 'E2EEVENT1', partner_id, id from e;`);
  await submittedProfile(PHONES[0], "Nandita");
  const pair = await proposedPair(PHONES.slice(1, 3));
  // Edits are from people already in: an approved member with photos.
  const member = await submittedProfile(PHONES[3], "Devika");
  psql(`update public.profiles set onboarding_state = 'active', job_title = 'Architect'
        where id = '${member}';
        insert into public.moderation_queue (item_type, item_id, user_id, reason)
        select 'photo', ph.id, ph.user_id, 'photo_check' from public.photos ph
        where ph.user_id = '${member}' and ph.position = 0;
        insert into public.moderation_queue (item_type, item_id, user_id, reason)
        values ('profile', '${member}', '${member}', 'profile_text_edited'),
               ('message', gen_random_uuid(), '${member}', 'word_list');
        with r as (
          insert into public.intro_responses
            (intro_id, user_id, kind, target_type, note, note_moderation)
          values ('${pair("id")}', '${pair("a_id")}', 'yes', 'profile',
                  'Your answer about monsoons made me smile.', 'pending')
          returning id, user_id)
        insert into public.moderation_queue (item_type, item_id, user_id, reason)
        select 'note', id, user_id, 'note_check' from r;`);

  await publicPages();
  await deleteAccount();
  await owner();
  await support();
  await partner();
  await both();
  await secondFactor();
} finally {
  await browser.close();
  dropEvent();
  cleanUp([...PHONES, LEAVER, UNKNOWN]);
  psql(`update public.cities set is_open = ${wasOpen === "t"} where code = 'blr'`);
}
finish();
