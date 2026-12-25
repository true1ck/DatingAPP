// What the app's browser checks share: the built web app on a local port, test
// members with a session already in the browser, and ways to find things on a
// Flutter screen. Local stack only.
import { execFileSync } from "node:child_process";
import { randomBytes, randomInt } from "node:crypto";
import { existsSync, readFileSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { extname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";
import { client, sleep, stackEnv } from "../lib.mjs";

export const env = stackEnv();
export const call = client(env);

const root = fileURLToPath(new URL("../../../", import.meta.url));
const project = readFileSync(join(root, "supabase/config.toml"), "utf8").match(/^project_id = "(.+)"/m)[1];

export function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", `supabase_db_${project}`, "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1"],
    { input: sql, encoding: "utf8" },
  ).trim();
}

const quote = (text) => `'${String(text).replaceAll("'", "''")}'`;

const TYPES = {
  ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".json": "application/json",
  ".wasm": "application/wasm", ".png": "image/png", ".jpg": "image/jpeg", ".ttf": "font/ttf", ".otf": "font/otf",
};

/** The release web build, with every unknown path answered by index.html. */
export async function serveApp(dir = process.env.WEB_DIR ?? join(root, "apps/mobile/build/web")) {
  if (!existsSync(join(dir, "main.dart.js"))) throw new Error(`No web build in ${dir}. See the header of this script.`);
  const server = createServer((request, response) => {
    const path = normalize(decodeURIComponent(new URL(request.url, "http://x").pathname));
    if (path === "/__blank") {
      response.writeHead(200, { "content-type": "text/html" });
      return response.end("<!doctype html><title>blank</title>");
    }
    let file = join(dir, path);
    if (!file.startsWith(dir) || !existsSync(file) || statSync(file).isDirectory()) file = join(dir, "index.html");
    response.writeHead(200, { "content-type": TYPES[extname(file)] ?? "application/octet-stream" });
    response.end(readFileSync(file));
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  return { url: `http://127.0.0.1:${server.address().port}`, close: () => server.close() };
}

const secretHeaders = () => ({ apikey: env.SECRET_KEY, authorization: `Bearer ${env.SECRET_KEY}` });

async function createUser(user) {
  const made = await call("/auth/v1/admin/users", { body: user, headers: secretHeaders() });
  if (made.status !== 200) throw new Error(`could not create a user: ${JSON.stringify(made.body)}`);
  return made.body.id;
}

async function passwordSignIn(credentials) {
  const session = await call("/auth/v1/token?grant_type=password", { body: credentials });
  if (session.status !== 200) throw new Error(`could not sign in: ${JSON.stringify(session.body)}`);
  return session.body;
}

/**
 * A member whose phone, basics and consent are done, in [state]. The number is
 * in the never-issued test range unless [prefix] says otherwise; a member who
 * signs in by code through the screens needs one the SMS hook will send to.
 */
export async function createMember({ name, gender, state, prefix = "9100" }) {
  const phone = `${prefix}${String(randomInt(1e8)).padStart(8, "0")}`;
  const password = `Pw-${randomBytes(12).toString("hex")}`;
  const id = await createUser({ phone, password, phone_confirm: true });
  psql(`update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';
        update public.profiles set first_name = ${quote(name)}, gender = ${quote(gender)},
          interested_in = array[${quote(gender === "woman" ? "man" : "woman")}]::public.gender[],
          birth_date = '1996-02-03', city_code = 'blr', intent = 'serious', height_cm = 170,
          languages = array['English','Kannada'], onboarding_state = ${quote(state)},
          area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
        where id = ${quote(id)};
        insert into public.consents (user_id, purpose, notice_version, granted)
        values (${quote(id)}, 'core_service', public.cfg('consent_notice_version') #>> '{}', true);`);
  return { id, name, phone, session: await passwordSignIn({ phone, password }) };
}

/** A café: for test members unless [test] is false. Returns its id. */
export function createVenue(name, { test = true } = {}) {
  return psql(`insert into public.venues (name, city_code, area_id, address, is_test)
    select ${quote(name)}, 'blr', id, '4 Museum Road', ${test} from public.areas
    where city_code = 'blr' order by name limit 1 returning id`).split("\n")[0];
}

export async function createReviewer() {
  const email = `reviewer-${randomBytes(6).toString("hex")}@e2e.test`;
  const password = `Pw-${randomBytes(12).toString("hex")}`;
  const id = await createUser({ email, password, email_confirm: true });
  psql(`insert into public.staff_roles (user_id, role) values (${quote(id)}, 'reviewer')`);
  const session = await passwordSignIn({ email, password });
  return { id, session };
}

export async function rpc(user, name, args = {}) {
  const answer = await call(`/rest/v1/rpc/${name}`, { token: user.session.access_token, body: args });
  if (answer.status >= 300) throw new Error(`${name}: ${JSON.stringify(answer.body)}`);
  return answer.body;
}

/**
 * Two members with a booked date, so that they can message, set up through the
 * calls the app and the admin site make.
 */
export async function bookedPair() {
  const staff = async (role) => {
    const user = await createReviewer();
    psql(`update public.staff_roles set role = ${quote(role)} where user_id = ${quote(user.id)}`);
    return user;
  };
  const [open_, matching] = psql(
    "select is_open || ',' || weekly_matching_open from public.cities where code = 'blr'",
  ).split(",");
  const owner = await staff("owner");
  const reviewer = await staff("reviewer");
  const asha = await createMember({ name: "Asha", gender: "woman", state: "active" });
  const ravi = await createMember({ name: "Ravi", gender: "man", state: "active" });
  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  psql(`update public.profiles set area_id = '${area}' where id in ('${asha.id}', '${ravi.id}')`);
  const venue = (
    await rpc(owner, "admin_venue_save", {
      venue: {
        name: "Filter House", address: "12 80 Feet Road", city_code: "blr", area_id: area,
        lat: 12.9719, lng: 77.6412, first_date_menu: "Two coffees and a slice",
      },
    })
  ).id;
  psql(`update public.venues set is_test = true where id = '${venue}'`);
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
      a_id: asha.id, b_id: ravi.id, note_for_a: "You both like long walks.", note_for_b: "You both cook.",
    })
  ).intro_id;
  await rpc(ravi, "respond_to_intro", { intro_id: intro, kind: "yes" });
  const dateId = (await rpc(asha, "respond_to_intro", { intro_id: intro, kind: "yes" })).date_id;
  const slot = (await rpc(asha, "get_date_options", { date_id: dateId })).options[0].slot_id;
  await rpc(asha, "book_date", { date_id: dateId, slot_id: slot });
  await rpc(ravi, "book_date", { date_id: dateId, slot_id: slot });
  return { asha, ravi, dateId, intro, venue, staff: [owner, reviewer], city: { open: open_, matching } };
}

export function cleanUpPair({ asha, ravi, venue, staff, city }) {
  const ids = [asha.id, ravi.id, ...staff.map((s) => s.id)].map(quote).join(",");
  psql(`delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
        delete from public.venues where id = ${quote(venue)};
        delete from auth.users where id in (${ids});
        update public.cities set is_open = ${city.open}, weekly_matching_open = ${city.matching}
        where code = 'blr';`);
}

/** A made-up picture, drawn in the browser. `hue` tells them apart. */
export async function picture(page, hue, { width = 1080, height = 1350 } = {}) {
  const data = await page.evaluate(
    ({ hue, width, height }) => {
      const canvas = document.createElement("canvas");
      canvas.width = width;
      canvas.height = height;
      const paint = canvas.getContext("2d");
      const sky = paint.createLinearGradient(0, 0, 0, height);
      sky.addColorStop(0, `hsl(${hue} 45% 72%)`);
      sky.addColorStop(1, `hsl(${(hue + 40) % 360} 40% 38%)`);
      paint.fillStyle = sky;
      paint.fillRect(0, 0, width, height);
      const circle = (x, y, r, colour) => {
        paint.fillStyle = colour;
        paint.beginPath();
        paint.arc(x, y, r, 0, Math.PI * 2);
        paint.fill();
      };
      circle(width / 2, height * 0.42, width * 0.2, `hsl(${(hue + 190) % 360} 35% 62%)`);
      circle(width / 2, height * 0.95, width * 0.36, `hsl(${(hue + 190) % 360} 35% 45%)`);
      return canvas.toDataURL("image/jpeg", 0.9).split(",")[1];
    },
    { hue, width, height },
  );
  return Buffer.from(data, "base64");
}

/**
 * No journey moves faster than a person. The app takes a second press on the
 * same spot, just after a screen has changed, for a double tap and drops it.
 * And closing a sheet steps the browser's history back a moment later, which
 * would undo a jump to another address made in that same moment.
 */
function paceClicks(page) {
  const locators = Object.getPrototypeOf(page.locator("body"));
  if (locators.paced) return;
  const click = locators.click;
  locators.click = async function pacedClick(options) {
    await this.page().waitForTimeout(750);
    return click.call(this, options);
  };
  const pages = Object.getPrototypeOf(page);
  const goto = pages.goto;
  pages.goto = async function pacedGoto(url, options) {
    await this.waitForTimeout(750);
    return goto.call(this, url, options);
  };
  locators.paced = true;
}

/**
 * The app in a fresh browser, signed in as [member]. The session is written the
 * way the app's secure storage keeps it in a browser (AES-GCM, the key beside
 * it), because the sign-in screens are not what these checks are about.
 */
export async function openApp(browser, app, member, path = "/", options = {}) {
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    colorScheme: "light",
    ...options,
  });
  const page = await context.newPage();
  paceClicks(page);
  page.problems = [];
  page.on("pageerror", (error) => page.problems.push(String(error)));
  page.on("response", (response) => {
    if (response.status() >= 400) page.problems.push(`${response.status()} ${response.url()}`);
  });
  page.on("console", (message) => {
    if (message.type() === "error") page.problems.push(message.text());
  });
  await page.goto(`${app.url}/__blank`);
  await page.evaluate(async (session) => {
    const base64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes)));
    const raw = crypto.getRandomValues(new Uint8Array(32));
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const key = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt"]);
    const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode(session));
    localStorage.setItem("FlutterSecureStorage", base64(raw));
    localStorage.setItem("FlutterSecureStorage.mila.session", `${base64(iv)}.${base64(sealed)}`);
  }, JSON.stringify(member.session));
  await page.goto(`${app.url}${path}`);
  await page.locator("flt-semantics").first().waitFor({ state: "attached", timeout: 30_000 });
  return page;
}

/** Anything on the screen that reads as [text], by its words or its label. */
export function said(page, text) {
  return page.locator("flt-semantics-host").getByText(text).or(page.getByLabel(text)).first();
}

export async function see(page, text, timeout = 20_000) {
  await said(page, text).waitFor({ state: "attached", timeout });
}

export async function press(page, name, options = {}) {
  const button = page.getByRole("button", { name, exact: options.exact ?? false }).first();
  await button.waitFor({ state: "attached", timeout: options.timeout ?? 20_000 });
  await button.click();
}

/** The labels on screen, for a failure report. */
export async function screenText(page) {
  return page.evaluate(() =>
    [...document.querySelectorAll("flt-semantics-host flt-semantics, flt-semantics-host input, flt-semantics-host textarea")]
      .map((node) => {
        const own = [...node.childNodes]
          .filter((child) => child.nodeName !== "FLT-SEMANTICS" && child.nodeName !== "FLT-SEMANTICS-CONTAINER")
          .map((child) => child.textContent)
          .join("");
        const label = node.getAttribute("aria-label") ?? own;
        const role = node.getAttribute("role") ?? node.nodeName.toLowerCase();
        return label.trim() ? `${role}: ${label.trim()}` : "";
      })
      .filter(Boolean)
      .join("\n"),
  );
}

/** Types into a field and makes sure all of it arrived: a slow machine can lose
 *  the first keys while Flutter is still attaching the field. */
export async function typeInto(field, text, delay = 5) {
  for (let attempt = 1; ; attempt++) {
    await field.click();
    await sleep(300);
    await field.pressSequentially(text, { delay });
    await sleep(300);
    const got = await field.inputValue();
    if (got === text) return;
    if (attempt === 3) throw new Error(`the field holds "${got}", not "${text}"`);
    await field.press("ControlOrMeta+a");
    await field.press("Backspace");
  }
}

export { sleep };
