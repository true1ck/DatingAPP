// The drop-night load test (plan section 20), against a local stack only.
//
//   npx supabase db reset            a fresh stack, then
//   node scripts/load/run.mjs        10,000 members, their drop, then k6
//
// Options: --members 10000 --chats 500 --opens 3000 --seconds 300
//          --production-limits   give the local API, live updates and gateway
//                                the room production has (restarts them)
// Needs k6 on the PATH (or K6=/path/to/k6) and the functions' local settings
// with the push stand-in (supabase/functions/.env; docs/runbooks/environments.md).
// It fills the database: reset it afterwards.
import { execFileSync, spawn } from "node:child_process";
import { createHmac } from "node:crypto";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { container, INTERNAL_API, listen, psql, sleep, stackEnv, startFakes, until } from "../e2e/lib.mjs";

const { values: args } = parseArgs({
  options: {
    members: { type: "string", default: "10000" },
    chats: { type: "string", default: "500" },
    opens: { type: "string", default: "3000" },
    seconds: { type: "string", default: "300" },
    "production-limits": { type: "boolean", default: false },
  },
});
const number = (name) => {
  const n = Number(args[name]);
  if (!Number.isInteger(n) || n < 0) throw new Error(`--${name} takes a whole number`);
  return n;
};
const [members, chats, opens, seconds] = ["members", "chats", "opens", "seconds"].map(number);

const env = stackEnv();
const here = (file) => fileURLToPath(new URL(file, import.meta.url));
const read = (file) => readFileSync(here(file), "utf8");
const docker = (...a) => execFileSync("docker", a, { encoding: "utf8" });
const took = (from) => `${((Date.now() - from) / 1000).toFixed(1)} s`;

/** A file of SQL with psql variables; returns its last line of output. */
function sql(file, variables) {
  const flags = Object.entries(variables).flatMap(([k, v]) => ["-v", `${k}=${v}`]);
  const out = execFileSync(
    "docker",
    ["exec", "-i", container("db"), "psql", "-U", "postgres", "-qAt", "-v", "ON_ERROR_STOP=1", ...flags],
    { input: read(file), encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
  );
  return out.trim().split("\n").at(-1);
}

/** Starts a local stack container again as it was, with these settings changed. */
function recreate(service, settings) {
  const name = container(service);
  const info = JSON.parse(docker("inspect", name))[0];
  const { Config: config, HostConfig: host } = info;
  const [network, attached] = Object.entries(info.NetworkSettings.Networks)[0];
  const env = [
    ...config.Env.filter((e) => !Object.hasOwn(settings, e.split("=")[0])),
    ...Object.entries(settings).map(([k, v]) => `${k}=${v}`),
  ];
  const health = config.Healthcheck?.Test?.[0] === "CMD-SHELL" ? config.Healthcheck.Test[1] : null;
  const [entry, ...first] = config.Entrypoint ?? [];
  docker("rm", "-f", name);
  docker(
    "run", "-d", "--name", name, "--network", network, "--restart", "unless-stopped",
    ...(attached.Aliases ?? []).flatMap((a) => ["--network-alias", a]),
    ...Object.entries(config.Labels).flatMap(([k, v]) => ["--label", `${k}=${v}`]),
    ...(host.ExtraHosts ?? []).flatMap((h) => ["--add-host", h]),
    ...env.flatMap((e) => ["-e", e]),
    ...(health ? ["--health-cmd", health, "--health-interval", "10s"] : []),
    ...(entry ? ["--entrypoint", entry] : []),
    config.Image, ...first, ...(config.Cmd ?? []),
  );
}

/** What deploy/compose.yml gives production that the local stack doesn't. */
async function productionLimits() {
  const compose = read("../../deploy/compose.yml");
  const settings = (pattern) =>
    Object.fromEntries([...compose.matchAll(pattern)].map((m) => [m[1], m[2]]));
  recreate("rest", settings(/^ +(PGRST_DB_POOL): "(\d+)"/gm));
  recreate("realtime", settings(/^ +(TENANT_[A-Z_]+|MAX_CONNECTIONS): "(\d+)"/gm));
  // Production's gateway (Envoy) takes 10,000 connections; the local one, 512.
  docker("exec", container("kong"), "sh", "-c",
    "grep -q worker_connections /home/kong/custom_nginx.template || " +
      "sed -i 's/multi_accept on;/multi_accept on;\\n    worker_connections 16384;/' /home/kong/custom_nginx.template; " +
      "kong reload --nginx-conf /home/kong/custom_nginx.template");
  await sleep(20_000);
  console.log("production limits: REST pool and live updates as deploy/compose.yml, 16,384 connections");
}

function prepare() {
  const secret = /^CRON_SECRET=(.+)$/m.exec(read("../../supabase/functions/.env"))?.[1];
  if (!secret) throw new Error("supabase/functions/.env has no CRON_SECRET");
  psql(`select vault.create_secret('${INTERNAL_API}', 'project_url')
          where not exists (select 1 from vault.secrets where name = 'project_url');
        select vault.create_secret('${secret.replaceAll("'", "''")}', 'cron_secret')
          where not exists (select 1 from vault.secrets where name = 'cron_secret');`);
}

/** A signed-in person's token, as Auth would give it. */
function token(sub) {
  const part = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const body = `${part({ alg: "HS256", typ: "JWT" })}.${
    part({ sub, role: "authenticated", aud: "authenticated", iat: now, exp: now + 3600 })
  }`;
  return `${body}.${createHmac("sha256", env.JWT_SECRET).update(body).digest("base64url")}`;
}

/** Sends as the staff button does: through the API, under its time limit. */
async function send(run) {
  const owner = psql(`
    insert into auth.users (id, instance_id, aud, role, email)
    select gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated',
           'authenticated', 'load-owner@example.test'
    where not exists (select 1 from auth.users where email = 'load-owner@example.test');
    insert into public.staff_roles (user_id, role)
    select id, 'owner' from auth.users where email = 'load-owner@example.test'
    on conflict do nothing;
    select id from auth.users where email = 'load-owner@example.test';`).split("\n").at(-1);
  const started = Date.now();
  const response = await fetch(`${env.API_URL}/rest/v1/rpc/admin_send_drop`, {
    method: "POST",
    headers: {
      apikey: env.PUBLISHABLE_KEY,
      authorization: `Bearer ${token(owner)}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({ run_id: run }),
  });
  if (response.ok) {
    console.log(`drop sent by the staff button in ${took(started)}`);
  } else {
    console.log(`FAIL the staff button can't send it: ${response.status} ${await response.text()}`);
    psql(`select public.send_drop('${run}')`);
    console.log(`drop sent as the schedule sends it in ${took(started)}`);
    process.exitCode = 1;
  }
  return started;
}

/**
 * The real drop is at 20:00 India time. Run at night, its pushes would wait for
 * the quiet hours to end, so they are let go now.
 */
function release(run) {
  psql(`update public.notifications set scheduled_for = now()
        where payload ->> 'run_id' = '${run}' and scheduled_for > now() and sent_at is null`);
}

/** Until every push of the drop has been given to the push vendor. */
async function drain(run, from) {
  const counts = () =>
    psql(`select count(*) filter (where sent_at is not null), count(*) from public.notifications
          where channel = 'push' and payload ->> 'run_id' = '${run}'`).split("|").map(Number);
  let half = false;
  for (;;) {
    const [done, all] = counts();
    if (!half && done >= all / 2) {
      half = true;
      console.log(`half of ${all} pushes sent after ${took(from)}`);
    }
    if (done === all) {
      const fake = await (await fetch(`http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}/pushes`)).json();
      console.log(`all ${all} pushes sent after ${took(from)} (vendor received ${fake.distinct}, ${fake.repeated.length} twice)`);
      return;
    }
    if (Date.now() - from > 600_000) throw new Error(`only ${done} of ${all} pushes after 10 minutes`);
    await sleep(2000);
  }
}

function k6(memberFile, chatFile, summary) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.env.K6 ?? "k6", ["run", "--summary-export", summary, here("drop.js")], {
      stdio: "inherit",
      env: {
        ...process.env,
        K6_NO_USAGE_REPORT: "true",
        API_URL: env.API_URL,
        API_KEY: env.PUBLISHABLE_KEY,
        JWT_SECRET: env.JWT_SECRET,
        MEMBERS_FILE: memberFile,
        CHATS_FILE: chatFile,
        OPENS: String(opens),
        SECONDS: String(seconds),
      },
    });
    child.on("error", reject);
    child.on("exit", resolve);
  });
}

await startFakes();
await fetch(`http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}/sent`, { method: "DELETE" });
if (args["production-limits"]) await productionLimits();
prepare();
let started = Date.now();
const run = sql("seed.sql", { members });
console.log(`${members} members and ${members / 2} approved pairs made in ${took(started)}`);
// One member has the app open as the drop goes out, and should hear it.
const watcher = psql(`select i.a_id from public.introductions i
  where i.run_id = '${run}' order by i.id desc limit 1`);
const app = await listen(env, token(watcher));
started = await send(run);
const told = await until(() => app.events.some((e) => e.event === "introductions"), 30, 100);
if (told) {
  console.log(`an open app heard the drop ${took(started)} after the send began`);
} else {
  console.log(`FAIL an open app did not hear the drop (joined: ${app.ready}, ${app.problem})`);
  process.exitCode = 1;
}
await app.close();
release(run);
await drain(run, started);

const work = mkdtempSync(join(tmpdir(), "mila-load-"));
const memberFile = join(work, "members.json");
const chatFile = join(work, "chats.json");
writeFileSync(memberFile, psql(`select json_agg(id) from auth.users where phone like '9170%'`));
writeFileSync(chatFile, chats > 0 ? sql("chats.sql", { chats }) : "[]");
psql("select extensions.pg_stat_statements_reset()");
const summaryFile = join(work, "summary.json");
const code = await k6(memberFile, chatFile, summaryFile);

const summary = JSON.parse(readFileSync(summaryFile, "utf8"));
const metrics = summary.metrics;
const ms = (name) => {
  const m = metrics[name];
  return m ? `median ${m.med?.toFixed(0)} ms, p95 ${m["p(95)"]?.toFixed(0)} ms, worst ${m.max?.toFixed(0)} ms` : "none";
};
console.log("\nResults");
for (const name of ["get_week_intros", "get_profile", "sign_photos", "send_message"]) {
  console.log(`  ${name.padEnd(16)} ${ms(`http_req_duration{name:${name}}`)}`);
}
console.log(`  chat delivery    ${ms("chat_delivery")}`);
console.log(`  opens            ${metrics.opens?.count ?? 0} members; dropped ${metrics.dropped_iterations?.count ?? 0}`);
console.log(`  messages         ${metrics.chat_sent?.count ?? 0} sent, ${metrics.chat_received?.count ?? 0} received live`);
console.log(`  failed calls     ${((metrics.failed_calls?.value ?? 0) * 100).toFixed(2)}%`);
console.log("\nThe database's time, by statement:");
console.log(psql(`
  select round(total_exec_time)::text || ' ms, ' || calls || ' calls, mean ' || round(mean_exec_time::numeric, 1)
    || ' ms: ' || left(regexp_replace(query, '\\s+', ' ', 'g'), 110)
  from extensions.pg_stat_statements order by total_exec_time desc limit 8`));
console.log(`\nsummary: ${summaryFile}`);
if (code !== 0) process.exitCode = 1;
