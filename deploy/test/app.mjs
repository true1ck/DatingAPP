// The app's web client in a real browser, behind Caddy: it starts under the
// content security policy, talks to this server and asks nothing of anyone
// else. MILA_ENV_FILE names the install; Chromium must trust its test CA.
import { readFileSync } from "node:fs";
import { chromium } from "playwright";

const env = Object.fromEntries(
  [...readFileSync(process.env.MILA_ENV_FILE, "utf8").matchAll(/^([A-Z0-9_]+)='(.*)'$/gm)].map(
    (match) => [match[1], match[2]],
  ),
);
const web = new URL(env.SITE_URL);
const api = new URL(env.SUPABASE_PUBLIC_URL);
let failures = 0;
function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}

const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  const blocked = [];
  const crashed = [];
  const elsewhere = new Set();
  const answers = [];
  page.on("console", (message) => {
    if (/Content Security Policy/i.test(message.text())) blocked.push(message.text());
  });
  page.on("pageerror", (error) => crashed.push(error.message));
  page.on("request", (request) => {
    const url = new URL(request.url());
    // Flutter fetches fonts for scripts it doesn't bundle from Google.
    const known = [web.host, api.host, "fonts.gstatic.com", ""].includes(url.host);
    if (!known) elsewhere.add(url.host);
  });
  page.on("response", (response) => {
    if (new URL(response.url()).host === api.host) answers.push(response.status());
  });
  await page.goto(`${web.origin}/app/`);
  // The app turns the semantics tree on, so what it shows is readable here.
  // Past the loading screen: that only happens once the server has answered.
  const shown = await page
    .waitForFunction(
      () =>
        !/^\/app\/(loading)?$/.test(location.pathname) &&
        [...document.querySelectorAll("flt-semantics-host *")]
          .map((node) => node.getAttribute("aria-label") ?? node.textContent)
          .join(" ")
          .trim(),
      null,
      { timeout: 90_000 },
    )
    .then((handle) => handle.jsonValue())
    .catch(() => "");
  check("the app starts and gets past loading", shown.length > 0, { crashed, blocked });
  console.log(`     first screen: "${shown.slice(0, 80)}" at ${new URL(page.url()).pathname}`);
  await page.waitForLoadState("networkidle").catch(() => {});
  check("it asks this server for its configuration", answers.includes(200), answers);
  check("nothing is blocked by the content policy", blocked.length === 0, blocked.slice(0, 3));
  check("nothing else is contacted", elsewhere.size === 0, [...elsewhere]);
  check("no uncaught error", crashed.length === 0, crashed.slice(0, 3));
} finally {
  await browser.close();
}
process.exit(failures ? 1 : 0);
