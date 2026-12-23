// The app checks' support module, changed in two places: the app is the one the
// install serves, and what they cut off to go offline is the API's public address.
// Anything the content policy blocks on the way fails the run.
import { readFileSync } from "node:fs";
import * as theirs from "../../scripts/e2e/app/support.mjs";

export * from "../../scripts/e2e/app/support.mjs";

const settings = readFileSync(process.env.MILA_ENV_FILE, "utf8");
const value = (key) => new RegExp(`^${key}='(.*)'$`, "m").exec(settings)[1];
const api = value("SUPABASE_PUBLIC_URL");
const blocked = [];
const watched = new WeakSet();

/** Records what the content policy blocks in any page of this browser context. */
export function watch(context) {
  if (watched.has(context)) return;
  watched.add(context);
  context.on("console", (message) => {
    if (/Content Security Policy/i.test(message.text())) blocked.push(message.text());
  });
}

export async function serveApp() {
  return { url: `${value("SITE_URL")}/app`, close() {} };
}

export function openApp(browser, app, ...rest) {
  const wrapped = {
    async newContext(options) {
      const context = await browser.newContext(options);
      // The checks write the session from a blank page on the app's address.
      await context.route("**/app/__blank", (route) =>
        route.fulfill({ contentType: "text/html", body: "<!doctype html><title>blank</title>" }),
      );
      for (const method of ["route", "unroute"]) {
        const real = context[method].bind(context);
        context[method] = (url, ...more) =>
          real(typeof url === "string" ? url.replace(theirs.env.API_URL, api) : url, ...more);
      }
      watch(context);
      return context;
    },
  };
  return theirs.openApp(wrapped, app, ...rest);
}

process.on("exit", () => {
  const ok = blocked.length === 0;
  console.log(`${ok ? "ok  " : "FAIL"} the content policy blocks nothing the app's screens need`);
  if (!ok) {
    console.log([...new Set(blocked)].slice(0, 5).join("\n"));
    process.exitCode = 1;
  }
});
