// The back office, through a browser: the support inbox, an erasure ordered for
// someone, the launch numbers, the settings and switches, and a colleague's
// authenticator. Part of ops.mjs, which signs the owner in and tidies up.
import { functionEnv } from "../lib.mjs";
import { as, check, env, look, member, psql, sleep, web } from "./lib.mjs";

const PHONES = ["919800000071", "919800000072", "919800000073"];
const MINE = `(select id from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")}))`;
const MESSAGE = "The E2E cafe was shut when we got there.";

export function cleanOffice() {
  psql(`delete from public.support_requests where user_id in ${MINE};
        delete from auth.users where phone in (${PHONES.map((p) => `'${p}'`).join(",")});`);
}

const person = (phone, name) =>
  member(
    phone,
    `first_name = '${name}', gender = 'woman', city_code = 'pnq',
     birth_date = date '1995-05-05', onboarding_state = 'active'`,
  );

async function supportInbox(page) {
  const writer = await person(PHONES[0], "Ishani");
  as(writer, `public.contact_support('grievance', '${MESSAGE}')`);
  await page.goto(`${web}/admin/support`);
  const card = page.getByRole("article").filter({ hasText: MESSAGE });
  const words = await card.innerText();
  check("a grievance shows who wrote and when it is owed", /Ishani/.test(words) && /Grievance/.test(words), words);
  await look(page, "support");
  await page.getByRole("link", { name: /^Privacy \(/ }).click();
  await page.waitForURL(/show=privacy/);
  check("and is not among privacy requests", (await card.count()) === 0, page.url());
  await page.goto(`${web}/admin/support`);
  await card.locator("summary", { hasText: "Reply" }).click();
  await card.getByLabel("Reply", { exact: true }).fill("Sorry. We have told the cafe.");
  await card.getByLabel("Close the message after sending").check();
  await card.getByRole("button", { name: "Send reply" }).click();
  await page.waitForURL(/done=closed/);
  const state = psql(`select q.status || ':' || r.text from public.support_requests q
                      join public.support_replies r on r.request_id = q.id
                      where q.user_id = '${writer}'`);
  check("the reply goes and the message closes", state === "closed:Sorry. We have told the cafe.", state);
  check("and it leaves the inbox", (await card.count()) === 0, null);
}

async function erasure(page) {
  const leaver = await person(PHONES[1], "Jaya");
  psql(`select public.delete_account('${leaver}')`);
  await page.goto(`${web}/admin/data-requests`);
  const row = page.getByRole("listitem").filter({ hasText: "Jaya" });
  check("a coming erasure is listed", (await row.count()) === 1, await page.getByRole("main").innerText());
  await look(page, "data-requests");
  await row.locator("summary", { hasText: "Erase now" }).click();
  await row.getByLabel("Why").fill("Asked us by email to do it now.");
  await row.getByRole("button", { name: "Erase now" }).click();
  await page.waitForURL(/done=erasure/);
  const due = psql(`select (erase_after <= now())::text from public.profiles where id = '${leaver}'`);
  check("an owner can have it done tonight", due === "true", due);
}

/** Someone who can no longer sign in gets their copy from staff. */
async function dataCopy(page) {
  const leaver = await person(PHONES[2], "Kiran");
  psql(`select public.delete_account('${leaver}')`);
  await page.goto(`${web}/admin/members/${leaver}`);
  const form = page.locator("details").filter({ hasText: "Make a copy of their data" });
  await form.locator("summary").click();
  await form.getByLabel("Why").fill("Asked for by email.");
  await form.getByRole("button", { name: "Make the copy" }).click();
  await page.waitForURL(/done=export_asked/);
  const request = () =>
    psql(`select concat_ws('|', id, status::text) from public.data_requests
          where user_id = '${leaver}'`).split("|");
  // The job that runs every minute, asked to run now.
  const secret = functionEnv().CRON_SECRET;
  for (let attempt = 0; attempt < 30 && request()[1] !== "ready"; attempt++) {
    await fetch(`${env.API_URL}/functions/v1/export-build`, {
      method: "POST",
      headers: { apikey: env.PUBLISHABLE_KEY, "x-cron-secret": secret },
    });
    await sleep(1000);
  }
  await page.goto(`${web}/admin/data-requests`);
  const link = page.locator(`a[href="/admin/data-requests/${request()[0]}/file"]`);
  check("the copy is offered to staff once it is made", (await link.count()) === 1,
    [request(), await page.getByRole("main").innerText()]);
  const file = await page.request.get(`${web}/admin/data-requests/${request()[0]}/file`);
  const text = await file.text();
  check(
    "and downloads privately, as their data",
    file.status() === 200 && /no-store/.test(file.headers()["cache-control"] ?? "") && text.includes("Kiran"),
    [file.status(), file.headers()["cache-control"], text.slice(0, 200)],
  );
}

async function numbers(page) {
  await page.goto(`${web}/admin/numbers`);
  await look(page, "numbers");
  await page.getByLabel("City").selectOption("pnq");
  await page.getByRole("button", { name: "Show" }).click();
  await page.waitForURL(/city=pnq/);
  const chosen = await page.getByLabel("City").inputValue();
  const health = await page.getByRole("heading", { level: 2, name: "Health" }).count();
  check("the numbers can be read for one city, with the service's health", chosen === "pnq" && health === 1, {
    chosen,
    health,
  });
}

async function settings(page) {
  const value = () => psql("select value::text from public.app_config where key = 'sms_ip_hourly_cap'");
  const before = value();
  await page.goto(`${web}/admin/config`);
  await look(page, "settings");
  await page.getByRole("searchbox", { name: "Find a setting" }).fill("website");
  await page.getByRole("button", { name: "Find", exact: true }).click();
  await page.waitForURL(/q=website/);
  const address = page
    .locator("tr")
    .filter({ has: page.locator('td[data-label="Setting"]', { hasText: "Website address" }) });
  check(
    "a setting is found by its words",
    (await address.count()) === 1 &&
      (await page.getByRole("link", { name: "Change SMS IP hourly cap" }).count()) === 0,
    page.url(),
  );
  // On an install made by `mila` the address follows the host's domains, so it isn't changed here.
  const change = address.getByRole("link", { name: "Change Website address" });
  if (await change.count()) {
    await change.click();
    await page.waitForURL(/config\/site_url/);
    await page.getByLabel("New value").fill("http://example.com");
    await page.getByRole("button", { name: "Review the change" }).click();
    await page.getByRole("main").getByRole("alert").waitFor();
    check(
      "an address the database would refuse is refused before there is anything to save",
      (await page.getByRole("button", { name: "Save this change" }).count()) === 0,
      await page.getByRole("main").innerText(),
    );
  } else {
    const words = await address.innerText();
    check("on a host the address is set there, and the page says so", /Set on the host/.test(words), words);
  }
  await page.goto(`${web}/admin/config`);
  await page.getByRole("link", { name: "Change SMS IP hourly cap" }).click();
  await page.waitForURL(/config\/sms_ip_hourly_cap/);
  const box = page.getByLabel("New value");
  await box.fill("0");
  await page.getByRole("button", { name: "Review the change" }).click();
  await page.getByRole("main").getByRole("alert").waitFor();
  check("a value out of range is refused", value() === before, value());
  await box.fill("31");
  await box.press("Enter");
  const save = page.getByRole("button", { name: "Save this change" });
  await save.waitFor();
  check("the old and new value show before anything is saved", value() === before, value());
  await look(page, "setting");
  await save.click();
  await page.waitForURL(/\/admin\/config\?done=/);
  check("then it is saved", value() === "31", value());
  const history = await page.getByRole("main").innerText();
  check("and the history says who", /ops@e2e\.test/.test(history), null);
  psql(`update public.app_config set value = '${before}' where key = 'sms_ip_hourly_cap'`);

  // Reviewed, saved, and put back with the version, so this run leaves nobody to ask again.
  const days = () => psql("select value::text from public.app_config where key = 'hard_delete_after_days'");
  const kept = days();
  await page.goto(`${web}/admin/config/hard_delete_after_days`);
  await page.getByLabel("New value").fill(String(Number(kept) + 1));
  await page.getByRole("button", { name: "Review the change" }).click();
  await page.getByRole("button", { name: "Save this change" }).waitFor();
  const said = await page.getByRole("main").innerText();
  check(
    "a change that asks everyone to agree again says so before it is saved",
    /asked to agree again/.test(said) && days() === kept,
    said,
  );

  // Saved through the API, as the owner does it: its role refuses what psql lets by.
  const version = () => psql("select value::text from public.app_config where key = 'consent_notice_version'");
  const told = version();
  await page.getByRole("button", { name: "Save this change" }).click();
  await Promise.race([
    page.waitForURL(/\/admin\/config\?done=/),
    page.getByRole("main").getByRole("alert").waitFor(),
  ]);
  check("and it can be saved", days() === String(Number(kept) + 1),
    await page.getByRole("main").innerText());
  const word = psql(`select count(*) from public.notifications n, public.app_config c
    where c.key = 'consent_notice_version' and n.kind = 'notice_changed'
      and n.payload ->> 'version' = c.value #>> '{}'`);
  check("and those who had agreed are told", Number(word) > 0, word);
  psql(`update public.app_config set value = '${kept}' where key = 'hard_delete_after_days';
        update public.app_config set value = '${told}' where key = 'consent_notice_version'`);

  // A switch for one city, and back to following the rest.
  await page.goto(`${web}/admin/config`);
  const row = page
    .getByRole("listitem")
    .filter({ has: page.locator("summary", { hasText: /^Switch / }) })
    .first();
  const summary = row.locator("summary");
  await summary.click();
  const key = await row.locator('input[name="key"]').inputValue();
  const own = () =>
    psql(`select coalesce((select enabled::text from public.feature_flags
          where key = '${key}' and city_code = 'pnq'), 'none')`);
  await row.getByLabel("Where").selectOption("pnq");
  await row.getByLabel("Switch", { exact: true }).selectOption("on");
  await row.getByRole("button", { name: "Save the switch" }).click();
  await page.waitForURL(/done=/);
  check("a switch can be set for one city", own() === "true", own());
  await page.goto(`${web}/admin/config`);
  await summary.click();
  await row.getByLabel("Where").selectOption("pnq");
  await row.getByLabel("Switch", { exact: true }).selectOption("default");
  await row.getByRole("button", { name: "Save the switch" }).click();
  await page.waitForURL(/done=/);
  check("and put back to the same as everywhere", own() === "none", own());

  // Introductions on in a closed city, which the server won't save.
  const city = () =>
    psql(`select concat_ws('|', max_male_share::float8, weekly_matching_open::text)
          from public.cities where code = 'pnq'`);
  const [shareBefore, openBefore, weeklyBefore] = psql(`select concat_ws('|', max_male_share,
      is_open::text, weekly_matching_open::text) from public.cities where code = 'pnq'`).split("|");
  psql("update public.cities set is_open = false, weekly_matching_open = true where code = 'pnq'");
  await page.goto(`${web}/admin/config`);
  await page.locator("summary", { hasText: "Change Pune" }).click();
  await page.getByLabel("Most men among members, percent").filter({ visible: true }).fill("61");
  const saveCity = page.getByRole("button", { name: "Save Pune" });
  await saveCity.click();
  const refused = page.getByRole("main").getByRole("alert");
  await refused.waitFor();
  check("introductions need the city open", /need the city to be open/.test(await refused.innerText()), city());
  await page.getByRole("checkbox", { name: /^Weekly introductions/ }).filter({ visible: true }).uncheck();
  await saveCity.click();
  await page.waitForURL(/done=/);
  check("a city's balance can be changed", city() === "0.61|false", city());
  psql(`update public.cities set max_male_share = ${shareBefore}, is_open = ${openBefore},
          weekly_matching_open = ${weeklyBefore} where code = 'pnq'`);
}

async function travel(page) {
  const areas = psql(`select id from public.areas where city_code = 'pnq' order by name limit 2`).split("\n");
  const [from, to] = areas;
  const minutes = (a, b) =>
    psql(`select coalesce((select minutes::text from public.area_travel_minutes
          where from_area = '${a}' and to_area = '${b}'), '')`);
  const before = [minutes(from, to), minutes(to, from)];
  await page.goto(`${web}/admin/config/areas?city=pnq&from=${from}`);
  await look(page, "areas");
  await page.locator(`#to_${to}`).fill("37");
  await page.getByRole("button", { name: "Save the times" }).click();
  await page.waitForURL(/done=/);
  check("a journey time is saved both ways", minutes(from, to) === "37" && minutes(to, from) === "37", [
    minutes(from, to),
    minutes(to, from),
  ]);
  for (const [a, b, was] of [[from, to, before[0]], [to, from, before[1]]]) {
    psql(
      was
        ? `update public.area_travel_minutes set minutes = ${was} where from_area = '${a}' and to_area = '${b}'`
        : `delete from public.area_travel_minutes where from_area = '${a}' and to_area = '${b}'`,
    );
  }
}

async function authenticator(page) {
  // Signed up by ops.mjs, and finished with by now: the reset signs them out.
  const colleague = psql("select id from auth.users where email = 'matcher@e2e.test'");
  psql(`insert into auth.mfa_factors (id, user_id, friendly_name, factor_type, status, secret, created_at, updated_at)
        values (gen_random_uuid(), '${colleague}', 'e2e', 'totp', 'verified', 'JBSWY3DPEHPK3PXP', now(), now())`);
  const factors = () => psql(`select count(*) from auth.mfa_factors where user_id = '${colleague}'`);
  await page.goto(`${web}/admin/staff`);
  const row = page.getByRole("row").filter({ hasText: "matcher@e2e.test" });
  await row.locator("summary", { hasText: "Reset" }).click();
  await row.getByRole("button", { name: "Remove their authenticator" }).click();
  await page.waitForURL(/done=mfa_reset/);
  check("an owner removes a colleague's lost authenticator", factors() === "0", factors());
}

export async function office(page) {
  cleanOffice();
  await supportInbox(page);
  await erasure(page);
  await dataCopy(page);
  await numbers(page);
  await settings(page);
  await travel(page);
  await authenticator(page);
}
