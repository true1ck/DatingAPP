// `mila staff link` in a real browser: the link signs its owner in to the staff
// pages, once. MILA_ENV_FILE names the install; Chromium must trust its test CA.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const settings = readFileSync(process.env.MILA_ENV_FILE, "utf8");
const value = (key) => new RegExp(`^${key}='(.*)'$`, "m").exec(settings)[1];
const mila = fileURLToPath(new URL("../mila", import.meta.url));
const said = execFileSync(mila, ["staff", "link", value("OWNER_EMAIL")], { encoding: "utf8" });
const link = /https:\/\/\S+token_hash=\S+/.exec(said)?.[0];
let failures = 0;
function check(name, ok, got) {
  console.log(`${ok ? "ok  " : "FAIL"} ${name}${ok ? "" : ` -> ${got}`}`);
  if (!ok) failures += 1;
}
check("mila prints a link to this website", link?.startsWith(`${value("SITE_URL")}/`), said);

const browser = await chromium.launch();
try {
  const open = async () => {
    const page = await (await browser.newContext()).newPage();
    await page.goto(link);
    await page.getByRole("button", { name: "Sign in" }).click();
    await page.waitForURL((url) => !url.pathname.startsWith("/auth/"));
    // /home sends someone with one role straight on: wait for where they end up.
    await page.getByRole("heading", { level: 1 }).filter({ hasNotText: "One more step" }).waitFor();
    return page;
  };
  const page = await open();
  check("it signs the owner in to the staff pages", new URL(page.url()).pathname === "/admin", page.url());
  const again = await open();
  check("and works only once", new URL(again.url()).pathname === "/login", again.url());
} finally {
  await browser.close();
}
process.exit(failures ? 1 : 0);
