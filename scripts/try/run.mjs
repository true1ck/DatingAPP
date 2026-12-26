// Starts the whole thing on this machine with sample data, for trying it out:
//   bash scripts/try.sh        (docs/runbooks/try.md)
// Everything is local and simulated: no text is sent, no money moves, no
// identity is checked. Ctrl-C stops it; the next start begins afresh.
import { execFileSync, spawn } from "node:child_process";
import { copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { createServer } from "node:net";
import { serve } from "./proxy.mjs";

function freePort(from) {
  return new Promise((resolve) => {
    const probe = createServer();
    probe.once("error", () => resolve(freePort(from + 1)));
    probe.listen(from, "127.0.0.1", () => probe.close(() => resolve(from)));
  });
}

const root = fileURLToPath(new URL("../..", import.meta.url)).replace(/\/$/, "");
const trial = `${root}/.trial`;
const PORT = Number(process.env.TRY_PORT ?? 8080);
const API_PORT = 54321;
// The website's own port is never typed by anyone, so take a free one: a machine
// often has something on 3000 already.
const WEB_PORT = Number(process.env.TRY_WEB_PORT) || (await freePort(3000));
const codespace = process.env.CODESPACE_NAME;
const origin = codespace
  ? `https://${codespace}-${PORT}.${process.env.GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN ?? "app.github.dev"}`
  : `http://localhost:${PORT}`;
// No tool here reports home; set on the process so that every child has it.
Object.assign(process.env, { SUPABASE_TELEMETRY_DISABLED: "1", DO_NOT_TRACK: "1", NEXT_TELEMETRY_DISABLED: "1" });
const env = { ...process.env };

const say = (text) => console.log(`\n== ${text}`);
const run = (command, args, options = {}) =>
  execFileSync(command, args, { cwd: root, env, stdio: "inherit", ...options });
const has = (command) => {
  try {
    execFileSync(command, ["--version"], { stdio: "ignore" });
    return true;
  } catch {
    return false;
  }
};
const read = (file) => (existsSync(file) ? readFileSync(file, "utf8") : "");
const commit = () => {
  try {
    return execFileSync("git", ["rev-parse", "HEAD"], { cwd: root, encoding: "utf8" }).trim();
  } catch {
    return "unknown";
  }
};

// Started already (a Codespace runs this again when you reopen it): leave it be.
if (await fetch(`http://127.0.0.1:${PORT}/try`).then((r) => r.ok, () => false)) {
  console.log(`\nAlready running. Open ${origin}/try`);
  process.exit(0);
}

mkdirSync(trial, { recursive: true });

// ---- The database, sign-in, files and server functions ------------------------
say("Starting the database and server (the first time downloads a few GB)");
if (!existsSync(`${root}/supabase/.env`)) copyFileSync(`${root}/supabase/.env.example`, `${root}/supabase/.env`);
const functionsEnv = `${root}/supabase/functions/.env`;
if (!existsSync(functionsEnv)) {
  const push = execFileSync(process.execPath, [`${root}/tools/fakes/fcm-account.mjs`], { encoding: "utf8" });
  writeFileSync(functionsEnv, read(`${root}/supabase/functions/.env.example`) + push);
}
run("npx", ["supabase", "stop", "--no-backup"], { stdio: "ignore" });
run("npx", ["supabase", "start", "-x", "studio,imgproxy,logflare,vector,supavisor"]);

const { startFakes, stackEnv } = await import("../e2e/lib.mjs");
await startFakes(); // stand-ins for text messages, email, payments and identity checks
const stack = stackEnv();

say("Adding sample people, a booked date with a chat, a café and an event");
const { seed, STAFF, HOST_EMAIL } = await import("./seed.mjs");
const { logins } = await seed(origin);

// ---- The member app, for a browser ----------------------------------------------
const stamp = `${origin} ${commit()}`;
const appDir = `${trial}/app`;
if (read(`${trial}/app.stamp`) !== stamp) {
  say("Building the member app (several minutes the first time)");
  rmSync(appDir, { recursive: true, force: true });
  const defines = {
    MILA_ENV: "prod",
    SUPABASE_URL: origin,
    SUPABASE_PUBLISHABLE_KEY: stack.PUBLISHABLE_KEY,
  };
  if (has("flutter")) {
    const mobile = { cwd: `${root}/apps/mobile` };
    run("sh", ["tool/gen.sh"], mobile);
    run("flutter", ["gen-l10n"], mobile);
    run("flutter", ["build", "web", "--release", "--no-web-resources-cdn", "--base-href", "/app/",
      ...Object.entries(defines).map(([k, v]) => `--dart-define=${k}=${v}`)], mobile);
    cpSync(`${root}/apps/mobile/build/web`, appDir, { recursive: true });
  } else {
    // No Flutter here: build it the way the real install does, inside Docker.
    const lock = Object.fromEntries(
      [...read(`${root}/deploy/versions.lock`).matchAll(/^([A-Z0-9_]+)=(.*)$/gm)].map((m) => [m[1], m[2]]),
    );
    const args = { ...lock, ...defines, APP: "flutter" };
    run("docker", ["build", "-f", "deploy/caddy.Dockerfile", "--target", "app-flutter", "-t", "mila-try-app",
      ...Object.entries(args).flatMap(([k, v]) => ["--build-arg", `${k}=${v}`]), "."]);
    const id = execFileSync("docker", ["create", "mila-try-app"], { encoding: "utf8" }).trim();
    run("docker", ["cp", `${id}:/out`, appDir]);
    run("docker", ["rm", id], { stdio: "ignore" });
  }
  writeFileSync(`${trial}/app.stamp`, stamp);
}

// ---- The website ----------------------------------------------------------------
const site = {
  ...env,
  NEXT_PUBLIC_SUPABASE_URL: origin,
  NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: stack.PUBLISHABLE_KEY,
  SUPABASE_INTERNAL_URL: `http://127.0.0.1:${API_PORT}`,
  SITE_URL: origin,
  WEB_APP_URL: "/app/",
  LEGAL_BLANKS: "allow",
};
if (read(`${trial}/web.stamp`) !== stamp || !existsSync(`${root}/apps/web/.next/standalone/apps/web/server.js`)) {
  say("Building the website");
  run("npm", ["run", "web:build"], { env: site });
  writeFileSync(`${trial}/web.stamp`, stamp);
}
// Served as the real install serves it (deploy/web.Dockerfile).
const built = `${root}/apps/web/.next/standalone/apps/web`;
cpSync(`${root}/apps/web/.next/static`, `${built}/.next/static`, { recursive: true });
cpSync(`${root}/apps/web/public`, `${built}/public`, { recursive: true });
const web = spawn(process.execPath, ["server.js"], {
  cwd: built,
  env: { ...site, PORT: String(WEB_PORT), HOSTNAME: "127.0.0.1" },
  stdio: ["ignore", "ignore", "inherit"],
});

// ---- One address for all of it --------------------------------------------------
const secret = { apikey: stack.SECRET_KEY, authorization: `Bearer ${stack.SECRET_KEY}`, "content-type": "application/json" };
async function signInLink(email) {
  const response = await fetch(`${stack.API_URL}/auth/v1/admin/generate_link`, {
    method: "POST",
    headers: secret,
    body: JSON.stringify({ type: "magiclink", email }),
  });
  const body = await response.json();
  return `/auth/confirm?token_hash=${encodeURIComponent(body.hashed_token)}&type=magiclink`;
}
const phone = (member) => member.phone.slice(3).replace(/^(\d{5})(\d{5})$/, "$1 $2");
const startPage = `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Try Mila</title><style>
body{font:17px/1.5 system-ui,sans-serif;max-width:34rem;margin:2rem auto;padding:0 1rem;color:#151515}
a.big{display:block;background:#151515;color:#fff;text-decoration:none;border-radius:12px;padding:.9rem 1rem;margin:.5rem 0}
code{font-size:1.05em;background:#eee;border-radius:6px;padding:.1rem .4rem}small{color:#666}</style>
<h1>Try Mila</h1>
<p><small>Sample data on a private test server. No text messages are sent and no money moves.</small></p>
<h2>The member app</h2>
<a class="big" href="/app/">Open the app</a>
<p>Choose <b>I already have an account</b>. The code is always <code>123456</code>.</p>
<p>${logins.map((l) => `<code>${phone(l)}</code> ${l.name}: ${l.shows}`).join("<br>\n")}</p>
<p><small>To watch a chat arrive live, sign in as Ananya in one browser and Arjun in a private window.</small></p>
<h2>The website</h2>
<a class="big" href="/">Public website</a>
<a class="big" href="/try/signin?as=owner">Sign in to your team's admin pages</a>
<a class="big" href="/try/signin?as=cafe">Sign in as a café partner</a>
<p><small>On the next page press the button to finish signing in. One browser holds one of these at a time.</small></p>`;

const server = await serve({
  port: PORT,
  apiPort: API_PORT,
  webPort: WEB_PORT,
  app: appDir,
  publicHost: new URL(origin).host,
  https: origin.startsWith("https:"),
  pages: async (url) => {
    if (url.pathname === "/try") return { body: startPage };
    if (url.pathname === "/try/signin") {
      const email = url.searchParams.get("as") === "cafe" ? HOST_EMAIL : STAFF.owner;
      return { status: 302, headers: { location: await signInLink(email) } };
    }
    return null;
  },
});

let stopping = false;
function stop() {
  if (stopping) return;
  stopping = true;
  say("Stopping");
  server.close();
  web.kill(); // the website this script started
  run("npx", ["supabase", "stop", "--no-backup"], { stdio: "ignore" });
  process.exit(0);
}
process.on("SIGINT", stop);
process.on("SIGTERM", stop);

say("Ready. Open this:");
console.log(`\n    ${origin}/try\n`);
if (codespace) console.log("Or use the Ports tab and open port 8080, then add /try to the address.");
console.log("Press Ctrl-C to stop.");
