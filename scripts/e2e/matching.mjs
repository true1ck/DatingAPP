// A matching week end to end with 200 made-up members: a test run, then the run,
// rules, review, send, close, the next week from the schedule, an event and an
// alert. Goes through the engine-trigger function and the real engine, which
// connects as its own database role. Run with the local stack up:
// npm run e2e:matching
import { execFileSync, spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { checkAlerts } from "./alerts.mjs";
import {
  INTERNAL_API,
  check,
  client,
  finish,
  functionEnv,
  psql,
  sleep,
  stackEnv,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const engineDir = fileURLToPath(new URL("../../services/engine", import.meta.url));
const venv = `${engineDir}/.venv/bin/python`;
// Where the local functions look for the engine.
const ENGINE_PORT = new URL(secrets.ENGINE_URL || "http://127.0.0.1:8100").port || "8100";
const python = process.env.ENGINE_PYTHON ?? (existsSync(venv) ? venv : "python3");
// The engine gets the role the migration made for it, not the owner's.
const enginePassword = randomUUID();
const engineUrl = Object.assign(new URL(env.DB_URL), {
  username: "mila_engine",
  password: enginePassword,
}).href;
const engineEnv = {
  ...process.env,
  DATABASE_URL: engineUrl,
  ENGINE_SECRET: secrets.ENGINE_SECRET,
  // Notes come from the template, so the checks don't depend on a model.
  ANTHROPIC_API_KEY: "",
};
const run = (...args) =>
  execFileSync(python, args, { cwd: engineDir, env: engineEnv, encoding: "utf8" });
// Seeding creates accounts, which the engine's role cannot.
const seed = (...args) =>
  execFileSync(python, args, {
    cwd: engineDir,
    env: { ...engineEnv, DATABASE_URL: env.DB_URL },
    encoding: "utf8",
  });
const engine = (...args) => JSON.parse(run("-m", "mila_engine.run", ...args).trim());

async function waitFor(what, read) {
  for (let attempt = 0; attempt < 60; attempt++) {
    const value = await read();
    if (value) return value;
    await sleep(1000);
  }
  throw new Error(`timed out waiting for ${what}`);
}

/** Pairs of a run that break a rule, judged by the database. */
const brokenPairs = (runId) =>
  Number(
    psql(`select count(*) from public.introductions i
      join public.profiles a on a.id = i.a_id join public.profiles b on b.id = i.b_id
      where i.run_id = '${runId}' and i.status <> 'cancelled' and (
        not public.in_matching_pool(a.id) or not public.in_matching_pool(b.id)
        or not (b.gender = any (a.interested_in) and a.gender = any (b.interested_in))
        or i.final_score < 0.6 or i.note_for_a is null or i.note_for_b is null
        or exists (
          select 1 from (values (a.id, b.id), (b.id, a.id)) v(me, them)
          join public.preferences p on p.user_id = v.me and p.importance = 'must'
          join public.profiles mine on mine.id = v.me
          join public.profiles other on other.id = v.them
          left join public.area_travel_minutes t
            on t.from_area = mine.area_id and t.to_area = other.area_id
          where not public.meets_preference(p.attribute, p.value, other, t.minutes)))`),
  );
const overCap = (runId) =>
  Number(
    psql(`select count(*) from (
      select m.id, count(*) as n from public.introductions i,
        lateral (values (i.a_id), (i.b_id)) m(id)
      where i.run_id = '${runId}' and i.status <> 'cancelled' group by m.id) x
      where x.n > public.member_weekly_cap(x.id)`),
  );

const password = randomUUID();
const email = `matcher-${Date.now()}@e2e.test`;
const cityBefore = psql(
  "select is_open || ',' || weekly_matching_open from public.cities where code = 'blr'",
).split(",");
const fakeMembers = "select id from auth.users where ltrim(phone, '+') like '9100%'";
/** The member's latest answer: to the notice in force, or to an earlier one. */
const agreed = (id, current) =>
  psql(`insert into public.consents (user_id, purpose, notice_version, granted)
        values ('${id}', 'core_service', ${
          current ? "public.cfg('consent_notice_version') #>> '{}'" : "'before'"
        }, true)`);
const cleanUp = () =>
  psql(`delete from public.event_picks where picker_id in (${fakeMembers});
        delete from public.events where title = 'E2E Sunday Run';
        delete from public.partners where name = 'E2E Runners';
        delete from public.introductions where a_id in (${fakeMembers});
        delete from public.match_runs where city_code = 'blr';
        delete from public.ops_alerts where kind like 'drop%';
        delete from vault.secrets where name in ('project_url', 'cron_secret');
        delete from auth.users where ltrim(phone, '+') like '9100%' or email = '${email}';
        update public.cities set is_open = ${cityBefore[0]},
          weekly_matching_open = ${cityBefore[1]} where code = 'blr';`);

let server;
try {
  cleanUp();
  seed("scripts/fake_city.py", "--city", "blr", "--size", "200");
  psql(`alter role mila_engine password '${enginePassword}'`);

  server = spawn(
    python,
    ["-m", "uvicorn", "mila_engine.api:create_app", "--factory", "--host", "0.0.0.0",
      "--port", ENGINE_PORT],
    { cwd: engineDir, env: engineEnv, stdio: ["ignore", "inherit", "inherit"] },
  );
  await waitFor("the engine", () =>
    fetch(`http://127.0.0.1:${ENGINE_PORT}/health`).then((r) => r.ok, () => false));

  const created = await call("/auth/v1/admin/users", {
    token: env.SECRET_KEY,
    headers: { apikey: env.SECRET_KEY },
    body: { email, password, email_confirm: true },
  });
  const signIn = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
  const token = signIn.body.access_token;
  const trigger = (body) => call("/functions/v1/engine-trigger", { token, body });
  const rpc = (name, body) => call(`/rest/v1/rpc/${name}`, { token, body });

  const refused = await trigger({ kind: "weekly", city_code: "blr" });
  check("only a reviewer can start a run", refused.status === 403, refused.body);
  psql(`insert into public.staff_roles (user_id, role) values ('${created.body.id}', 'reviewer')`);

  // Seeded numbers start +91 00, so these are all test members: a run by hand
  // can pair them among themselves, and the real run never sees them.
  const trial = await trigger({ kind: "manual", city_code: "blr", test: true });
  check("a test run is accepted", trial.status === 202, trial.body);
  const trialRun = await waitFor("the test run", () =>
    psql(`select id from public.match_runs where city_code = 'blr' and kind = 'manual'
          and status = 'proposed' and params ->> 'test' = 'true'`));
  const strangers = Number(psql(`select count(*) from public.match_run_pool q
    join public.profiles p on p.id = q.user_id where q.run_id = '${trialRun}' and not p.is_test`));
  const tried = Number(psql(
    `select count(*) from public.introductions where run_id = '${trialRun}'`));
  check("and pairs test members only", tried >= 80 && strangers === 0, { tried, strangers });
  const real = engine("--city", "blr", "--kind", "manual");
  check("a real run has no test members in it", real.pool === 0 && real.proposed === 0, real);
  psql(`delete from public.introductions where run_id in ('${trialRun}', '${real.run_id}');
        delete from public.match_runs where id in ('${trialRun}', '${real.run_id}');
        -- From here on they stand in for real members.
        update public.profiles set is_test = false where id in (${fakeMembers});`);

  const started = await trigger({ kind: "weekly", city_code: "blr" });
  check("the run is accepted", started.status === 202, started.body);
  const first = await waitFor("the run", () =>
    psql("select id from public.match_runs where city_code = 'blr' and status = 'proposed'"));

  // The rules
  const detail = (await rpc("admin_match_run", { run_id: first })).body;
  const pairs = detail.pairs;
  check("most of the city gets an introduction", pairs.length >= 80, pairs.length);
  check("every pair is a candidate by the database's own rules", brokenPairs(first) === 0,
    brokenPairs(first));
  check("nobody is over their weekly limit", overCap(first) === 0, overCap(first));
  check("running again changes nothing", engine("--city", "blr").already_run === true);
  const [top, extra] = [overCap(first), engine("--city", "blr", "--kind", "manual")];
  check("a re-run stays within the week's limits",
    top === 0 && overCap(extra.run_id) === 0 && overCap(first) === 0, extra);
  psql(`delete from public.introductions where run_id = '${extra.run_id}';
        delete from public.match_runs where id = '${extra.run_id}';`);

  // Review
  const act = (intro_id, action, more = {}) =>
    rpc("admin_pair_action", { intro_id, action, ...more });
  const held = pairs[0];
  check("a pair can be held", (await act(held.intro_id, "hold")).body.status === "held");
  const whileHeld = await trigger({ kind: "notes", intro_ids: [held.intro_id] });
  const stillHeld = psql(`select status from public.introductions where id = '${held.intro_id}'`);
  check("new notes leave a held pair on hold", whileHeld.body.rewritten === 1 && stillHeld === "held",
    { status: stillHeld, ...whileHeld.body });
  const phone = await act(pairs[1].intro_id, "edit_note", { note_for_a: "Call 98765 43210" });
  check("a note can't carry a number", phone.body.message === "contains_contact_details",
    phone.body);

  let swapped = null;
  for (const pair of pairs.slice(1)) {
    const keep = pair.a.gender === "man" ? pair.a : pair.b;
    const options = (await rpc("admin_swap_candidates", {
      intro_id: pair.intro_id, keep_id: keep.id,
    })).body;
    const free = options.find(
      (c) => !c.at_cap && ![pair.a.id, pair.b.id].includes(c.member.id));
    if (!free) continue;
    swapped = (await act(pair.intro_id, "swap", { keep_id: keep.id, swap_with: free.member.id }))
      .body;
    break;
  }
  check("a pair can be swapped", swapped?.status === "proposed", swapped);
  const partial = (await rpc("admin_approve_all", { run_id: first, min_score: 0 })).body;
  check("a swapped pair waits for its note", partial.skipped_no_note === 1, partial);
  const [asked] = psql(`select a_id from public.introductions
    where id = '${swapped.intro_id}'`).split(",");
  agreed(asked, false);
  const unagreed = await trigger({ kind: "notes", intro_ids: [swapped.intro_id] });
  check("no note is written about someone yet to agree again, and the desk is told why",
    unagreed.body.rewritten === 0 && unagreed.body.not_agreed === 1, unagreed.body);
  agreed(asked, true);
  const rewritten = await trigger({ kind: "notes", intro_ids: [swapped.intro_id] });
  check("the engine writes it once they have", rewritten.body.rewritten === 1, rewritten.body);
  check("and it can then be approved",
    (await act(swapped.intro_id, "approve")).body.status === "approved");

  // Send
  const sent = (await rpc("admin_send_drop", { run_id: first })).body;
  const delivered = Number(psql(`select count(*) from public.introductions
    where run_id = '${first}' and status = 'sent'
      and expires_at - sent_at = interval '48 hours'`));
  check("approved pairs are sent for 48 hours", delivered === pairs.length - 1,
    { delivered, proposed: pairs.length, sent });
  const told = Number(psql("select count(*) from public.notifications where kind = 'weekly_drop'"));
  check("each member is told once", told === sent.members, { told, sent });

  // Close: one member answers, the rest ignore it.
  const [intro, answered] = psql(`select id || ',' || a_id from public.introductions
    where run_id = '${first}' and status = 'sent' limit 1`).split(",");
  psql(`insert into public.intro_responses (intro_id, user_id, kind, pass_reason)
        values ('${intro}', '${answered}', 'pass', 'timing');
        update public.introductions set expires_at = now() - interval '1 minute'
        where run_id = '${first}' and status = 'sent';
        select public.close_expired_intros();`);
  const after = psql(`select
    (select ignored_weeks from public.profiles where id = '${answered}') || ',' ||
    (select count(*) from public.profiles where ignored_weeks = 1 and reliability = 0.9) || ',' ||
    (select settled_at is not null from public.match_runs where id = '${first}')`).split(",");
  check("unanswered introductions close and are counted",
    after[0] === "0" && Number(after[1]) === sent.members - 1 && after[2] === "true", after);

  // The next week, started by the schedule as on a Wednesday night.
  const week = psql(`select week_start from public.match_runs where id = '${first}'`);
  const wednesday = `(date '${week}' - 1 + time '23:00') at time zone 'Asia/Kolkata'`;
  // Two weeks back: after the drop time on a drop day, one week back is today,
  // which this script gives the next run further down.
  psql(`update public.match_runs set week_start = week_start - 14 where id = '${first}';
        update public.profiles set last_intro_at = now() - interval '7 days'
        where last_intro_at is not null;
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);
  const kicked = psql(`select public.start_weekly_runs(${wednesday})`);
  check("the schedule starts the weekly run", kicked === "1", kicked);
  const next = JSON.parse(await waitFor("the scheduled run", () =>
    psql(`select json_build_object('run_id', id, 'proposed', pairs_proposed)
          from public.match_runs where city_code = 'blr' and kind = 'weekly'
            and status = 'proposed' and id <> '${first}'`)));
  check("the next week runs", next.proposed > 40, next);
  check("and obeys the same rules", brokenPairs(next.run_id) === 0 && overCap(next.run_id) === 0,
    { broken: brokenPairs(next.run_id), over: overCap(next.run_id) });
  const again = psql(`select public.start_weekly_runs(${wednesday})`);
  check("and the schedule does not start it twice", again === "0", again);
  const repeated = Number(psql(`select count(*) from public.introductions x
    join public.introductions y on (x.a_id, x.b_id) = (y.a_id, y.b_id)
    where x.run_id = '${first}' and x.status <> 'cancelled' and y.run_id = '${next.run_id}'`));
  check("no pair is introduced twice, held ones included", repeated === 0, repeated);

  // Nobody reviews it before the drop.
  psql(`update public.match_runs set week_start = (now() at time zone 'Asia/Kolkata')::date
        where id = '${next.run_id}';
        select public.hold_unreviewed_pairs();
        select public.send_due_drops();`);
  const unreviewed = Number(psql(`select count(*) from public.introductions
    where run_id = '${next.run_id}' and sent_at is not null`));
  check("an unreviewed drop sends nothing", unreviewed === 0, unreviewed);

  // An event: two pairs who ticked each other, one of the four yet to agree again.
  const couple = (not) => psql(`select w.id || ',' || m.id
    from public.profiles w, public.profiles m
    where w.id in (${fakeMembers}) and m.id in (${fakeMembers})
      and w.gender = 'woman' and m.gender = 'man'
      and w.id <> all (array[${not}]::uuid[]) and m.id <> all (array[${not}]::uuid[])
      and not public.pair_is_excluded(w.id, m.id)
      and public.member_is_safe(w.id) and public.member_is_safe(m.id)
    limit 1`).split(",");
  const [one, two] = couple("");
  const [three, four] = couple(`'${one}', '${two}'`);
  agreed(three, false);
  psql(`with p as (
          insert into public.partners (name, kind, city_code, contact_email)
          values ('E2E Runners', 'run_club', 'blr', 'runners@e2e.test') returning id)
        insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
          picks_close_at)
        select id, 'blr', 'E2E Sunday Run', now() - interval '3 days',
          now() - interval '70 hours', 20, now() - interval '1 hour' from p;
        update public.events set picks_close_at = now() - interval '1 hour'
        where title = 'E2E Sunday Run';
        insert into public.event_picks (event_id, picker_id, picked_id)
        select e.id, v.picker::uuid, v.picked::uuid from public.events e,
          (values ('${one}', '${two}'), ('${two}', '${one}'),
                  ('${three}', '${four}'), ('${four}', '${three}')) v(picker, picked)
        where e.title = 'E2E Sunday Run';
        select public.start_event_runs();`);
  const matched = await waitFor("the event match", () =>
    psql(`select source || '|' || status || '|' || note_for_a from public.introductions
      where source = 'event' and a_id = least('${one}'::uuid, '${two}'::uuid)
        and b_id = greatest('${one}'::uuid, '${two}'::uuid)`));
  check("mutual picks are introduced without review",
    matched === "event|sent|You both picked each other at E2E Sunday Run.", matched);
  const early = psql(`select count(*) from public.introductions where source = 'event'
    and a_id = least('${three}'::uuid, '${four}'::uuid)
    and b_id = greatest('${three}'::uuid, '${four}'::uuid)`);
  check("but not with someone yet to agree again", early === "0", early);

  await checkAlerts({ call, staffToken: token });
} finally {
  server?.kill();
  cleanUp();
  psql("alter role mila_engine password null");
}
finish();
