// A test matching run the way staff start one, on the stack's own engine: the
// public engine-trigger function, the shared engine secret, and the database
// through the role the engine is given. Needs seeded test members (mila
// seed-test) and the test ports of compose.ci.yml. MILA_ENV_FILE and
// NODE_EXTRA_CA_CERTS as for check.mjs.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

const env = Object.fromEntries(
  [...readFileSync(process.env.MILA_ENV_FILE, "utf8").matchAll(/^([A-Z0-9_]+)='(.*)'$/gm)].map(
    (match) => [match[1], match[2]],
  ),
);
assert.equal(env.MILA_MODE, "internal", "only against a test install");
const sql = (query) =>
  execFileSync(
    "docker",
    ["exec", `${env.MILA_PROJECT}-db-1`, "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1",
      "-c", query],
    { encoding: "utf8" },
  ).trim();

async function post(base, path, key, body, token) {
  const response = await fetch(`${base}${path}`, {
    method: "POST",
    headers: {
      apikey: key,
      "content-type": "application/json",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify(body),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}

const email = `engine-${Date.now()}@mila.test`;
const password = randomUUID();
// The admin API is closed at the proxy, so the reviewer is made on the test port.
const created = await post(
  "http://127.0.0.1:55421",
  "/auth/v1/admin/users",
  env.SUPABASE_SECRET_KEY,
  { email, password, email_confirm: true },
  env.SUPABASE_SECRET_KEY,
);
assert.ok(created.body?.id, `reviewer account: ${created.status}`);
let run = null;
// Matching only looks at cities that are open for it.
const wasOpen = sql("select weekly_matching_open from public.cities where code = 'blr'");
try {
  sql("update public.cities set weekly_matching_open = true where code = 'blr'");
  sql(`insert into public.staff_roles (user_id, role) values ('${created.body.id}', 'reviewer')`);
  // Passwords are not taken at the proxy, so this account signs in on the test port.
  const signIn = await post(
    "http://127.0.0.1:55421",
    "/auth/v1/token?grant_type=password",
    env.SUPABASE_PUBLISHABLE_KEY,
    { email, password },
  );
  const accepted = await post(
    env.SUPABASE_PUBLIC_URL,
    "/functions/v1/engine-trigger",
    env.SUPABASE_PUBLISHABLE_KEY,
    { kind: "manual", city_code: "blr", test: true },
    signIn.body?.access_token,
  );
  assert.equal(accepted.status, 202, `the run was not accepted: ${JSON.stringify(accepted.body)}`);
  for (let attempt = 0; attempt < 60 && !run; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 1000));
    const row = sql(`select id || ' ' || pool_size || ' ' || pairs_proposed from public.match_runs
      where city_code = 'blr' and params ->> 'test' = 'true' and status = 'proposed'
      order by started_at desc limit 1`);
    if (row) run = row.split(" ");
  }
  assert.ok(run, "no run was recorded: see the engine's log");
  const [, pool, pairs] = run;
  assert.ok(Number(pool) >= 2 && Number(pairs) >= 1, `pool ${pool}, pairs ${pairs}`);
  console.log(`ok    the engine matched ${pool} test members into ${pairs} proposed pair(s)`);

  // The runbook's way, from the PC itself.
  const byHand = JSON.parse(
    execFileSync(
      "docker",
      ["exec", `${env.MILA_PROJECT}-engine-1`, "python", "-m", "mila_engine.run", "--city", "blr",
        "--kind", "manual", "--test"],
      { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] },
    ).trim().split("\n").at(-1),
  );
  sql(`delete from public.introductions where run_id = '${byHand.run_id}';
       delete from public.match_runs where id = '${byHand.run_id}'`);
  assert.equal(byHand.pool, Number(pool), JSON.stringify(byHand));
  console.log("ok    and the command for a run by hand works");
} finally {
  if (run) {
    sql(`delete from public.introductions where run_id = '${run[0]}';
         delete from public.match_runs where id = '${run[0]}'`);
  }
  sql(`delete from auth.users where id = '${created.body.id}'`);
  sql(`update public.cities set weekly_matching_open = ${wasOpen === "t"} where code = 'blr'`);
}
