// Safety through a real local stack: a shared date link a signed-out friend can
// open, a missed check-in that reaches the on-call phone through pg_cron, a call
// for help, a report that the reported member cannot trace, a ban that stops
// sign-in, an unban, feedback, an account closed as under age while a call for
// help is open, and guessing codes. The stand-ins receive the
// texts. Takes about three minutes. Run with the local stack up:
// npm run e2e:safety
import { randomUUID } from "node:crypto";
import {
  INTERNAL_API,
  check,
  client,
  finish,
  functionEnv,
  psql,
  received,
  setUpMember,
  signInByPhone,
  sleep,
  smsCode,
  stackEnv,
  staffUser,
  startFakes,
  until,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const FAKES = `http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}`;
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user?.token, body });
const rows = (user, query) => call(`/rest/v1/${query}`, { method: "GET", token: user.token });

const made = [];
const staff = [];
let venue = null;
const siteBefore = psql("select value::text from public.app_config where key = 'site_url'");
const paymentsBefore = psql(
  "select value::text from public.app_config where key = 'payments_enabled'",
);

async function member(name, gender) {
  const user = await signInByPhone(call);
  made.push(user.id);
  setUpMember(user.id, name, gender);
  await rpc(user, "register_device", {
    fcm_token: `${name}-${randomUUID()}-${"x".repeat(30)}`,
    platform: "android",
    app_version: "1.0.0",
  });
  return user;
}

/** Two members with a booked date starting `minutes` from now; its ids. */
function bookedDate(one, two, minutes) {
  const slot = psql(`insert into public.venue_slots (venue_id, starts_at, capacity)
    values ('${venue}', date_trunc('minute', now()) + interval '${minutes} minutes', 5)
    on conflict (venue_id, starts_at) do update set capacity = 5 returning id`).split("\n")[0];
  const intro = psql(`insert into public.introductions (city_code, a_id, b_id, status,
      note_for_a, note_for_b, sent_at, expires_at, mutual_at)
    values ('blr', least('${one.id}'::uuid, '${two.id}'), greatest('${one.id}'::uuid, '${two.id}'),
      'mutual', 'a', 'b', now(), now() + interval '48 hours', now())
    returning id`).split("\n")[0];
  const date = psql(`insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
    values ('${intro}', '{}', now(), now() + interval '72 hours') returning id`).split("\n")[0];
  psql(`select public.slot_take('${slot}');
    update public.dates set status = 'booked', confirmed_at = now(), slot_id = '${slot}'
    where id = '${date}'`);
  const conversation = psql(`select id from public.conversations where date_id = '${date}'`);
  return { date, conversation, intro };
}

const onCallTexts = async (kind) =>
  (await received("sms")).filter((m) => m.variables.kind === kind);

try {
  await startFakes();
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');
        update public.app_config set value = '"https://mila.example"' where key = 'site_url';
        update public.app_config set value = 'false' where key = 'payments_enabled';
        delete from public.rate_limits where bucket in ('code', 'redeem');`);
  venue = psql(`insert into public.venues (name, city_code, area_id, address)
    select 'Lantern Cafe', 'blr', id, '4 Museum Road' from public.areas
    where city_code = 'blr' and name = 'Indiranagar' returning id`).split("\n")[0];

  const officer = await staffUser(call, env, "safety");
  staff.push(officer);
  const asha = await member("Asha", "woman");
  const ravi = await member("Ravi", "man");
  const meera = await member("Meera", "woman");
  const kiran = await member("Kiran", "man");

  // --------------------------------------------------------- share my date
  const first = bookedDate(asha, ravi, 20);
  const link = await rpc(asha, "create_share_link", { date_id: first.date });
  check("she gets a link for her date",
    link.status === 200 && /^https:\/\/mila\.example\/s\/[\w-]{20,}$/.test(link.body.url),
    link.body);
  const token = link.body.url.split("/s/")[1];
  const shared = await rpc(null, "get_shared_date", { token });
  check("a signed-out friend sees where and when",
    shared.body?.first_name === "Asha" && shared.body.venue_name === "Lantern Cafe" &&
      shared.body.checkin === "not_due", shared.body);
  check("and nothing about the other person",
    !JSON.stringify(shared.body).includes("Ravi") &&
      !JSON.stringify(shared.body).includes(ravi.id), shared.body);
  const links = await rows(ravi, "share_links?select=*");
  check("he can't see that she shared it", links.body?.length === 0, links.body);

  // ------------------------------------------- a missed check-in, by pg_cron
  // Half an hour has gone by since it was due, less a few seconds.
  psql(`update public.venue_slots set starts_at = now() - interval '75 minutes'
          where id = (select slot_id from public.dates where id = '${first.date}');
        update public.date_checkins set due_at = now() - interval '29 minutes 55 seconds'
          where date_id = '${first.date}'`);
  const answered = await rpc(ravi, "checkin", { date_id: first.date, answer: "all_good" });
  check("he checks in",
    answered.body?.checkin.answer === "all_good" && answered.body.emergency_number === "112",
    answered.body);
  const item = () =>
    psql(`select priority || ':' || reason from public.date_checkins
          where date_id = '${first.date}' and user_id = '${asha.id}' and escalated_at is not null`);
  check("hers is raised within a minute of the half hour", await until(item, 90, 2000),
    psql(`select status, return_message from cron.job_run_details
          order by start_time desc limit 5`));
  check("as a P0", item() === "p0:missed", item());
  const oncall = await until(async () => (await onCallTexts("checkin_missed")).at(0), 90, 2000);
  check("and the on-call phone gets a text",
    oncall && secrets.ONCALL_PHONES.includes(oncall.to.replace(/^\+/, "")), oncall);
  check("which names nobody", oncall && !JSON.stringify(oncall).includes("Asha"), oncall);
  const after = await rpc(null, "get_shared_date", { token });
  check("her friend sees that someone is following up", after.body?.checkin === "following_up",
    after.body);

  // --------------------------------------------------------------- need help
  const helped = await rpc(ravi, "checkin", { date_id: first.date, answer: "need_help" });
  check("he asks for help", helped.body?.checkin.answer === "need_help", helped.body);
  check("and the on-call phone hears at once",
    await until(async () => (await onCallTexts("checkin_help")).at(0), 90, 2000),
    await received("sms"));

  const home = await rpc(officer, "admin_home");
  check("the officer's home shows the safety queue",
    home.body?.queues.some((q) => q.queue === "safety" && q.count >= 2) &&
      home.body.alerts.some((a) => a.severity === "p0"), home.body);
  const queue = (await rpc(officer, "admin_safety_queue")).body;
  const mine = queue.filter((i) => [asha.id, ravi.id].includes(i.reporter?.id));
  check("with both check-ins and their numbers",
    mine.length === 2 && mine.every((i) => i.item === "checkin" && i.priority === "p0") &&
      mine.every((i) => i.date.venue_name === "Lantern Cafe" && i.reporter.phone_e164), mine);
  for (const one of mine) {
    const closed = await rpc(officer, "admin_checkin_resolve", {
      checkin_id: one.id,
      outcome: "safe",
      note: "Spoke on the phone.",
    });
    check(`${one.reporter.first_name}'s is closed with a note`, closed.status < 300, closed.body);
  }
  check("and their alerts with them",
    psql(`select count(*) from public.ops_alerts
          where kind like 'checkin%' and resolved_at is null`) === "0");

  // ------------------------------------------------------------------ report
  const second = bookedDate(meera, kiran, 26 * 60);
  await rpc(kiran, "send_message", {
    id: randomUUID(),
    conversation_id: second.conversation,
    body: "Send me some money before we meet.",
  });
  const report = await rpc(meera, "report_user", {
    reported_id: kiran.id,
    context_type: "chat",
    context_id: second.conversation,
    category: "scam",
    details: "Asked for money.",
  });
  check("she reports him and gets a reference",
    report.status === 200 && /^R-[0-9A-F]{8}$/.test(report.body.reference), report.body);
  const theirs = (await rpc(kiran, "get_date", { date_id: second.date })).body;
  check("their date is off, without saying who asked",
    theirs.status === "cancelled" && theirs.cancelled_by === "unknown", theirs);
  for (const table of ["reports", "blocks", "report_evidence"]) {
    const seen = await rows(kiran, `${table}?select=*`);
    check(`he can read no ${table}`, seen.status >= 400 || seen.body.length === 0, seen.body);
  }
  const notices = (await rpc(kiran, "get_notifications")).body;
  check("and nothing he was told names her",
    !/meera|report/i.test(JSON.stringify(notices)), notices);
  const detail = await rpc(officer, "admin_report", { report_id: report.body.report_id });
  check("the officer reads the copied chat",
    detail.body?.evidence.messages.some((m) => m.body.includes("money")), detail.body);
  const blocks = await rpc(meera, "list_blocks");
  check("she sees who she blocked", blocks.body?.[0]?.first_name === "Kiran", blocks.body);

  // --------------------------------------------------------------------- ban
  const banned = await rpc(officer, "admin_ban", {
    user_id: kiran.id,
    reason: "Asked members for money.",
  });
  check("the officer bans him", banned.body?.state === "banned", banned.body);
  const carried = () =>
    psql(`select count(*) from public.access_changes
          where user_id = '${kiran.id}' and action = 'ban' and done_at is not null`) === "1";
  check("the sign-in service is told at once", await until(carried, 30),
    psql(`select error from public.access_changes where user_id = '${kiran.id}'`));
  const refresh = await call("/auth/v1/token?grant_type=refresh_token", {
    body: { refresh_token: kiran.refreshToken },
  });
  check("his session can't be refreshed", refresh.status >= 400, refresh.body);
  const profile = await rpc(kiran, "get_profile", { user_id: asha.id });
  check("his old token opens nothing", profile.body?.message === "account_closed", profile.body);
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  const code = await call("/auth/v1/otp", { body: { phone: kiran.phone } });
  await sleep(2000);
  check("his number is answered like any other, and no code is sent to it",
    code.status === 200 && !(await received("sms")).some((m) => m.to === kiran.phone), code);
  check("the number is blocked",
    psql(`select count(*) from public.blocked_phones where reason = 'banned'`) !== "0");

  const unbanned = await rpc(officer, "admin_unban", {
    user_id: kiran.id,
    note: "Appeal accepted.",
  });
  check("unbanned on appeal", unbanned.status < 300, unbanned.body);
  const lifted = () =>
    psql(`select count(*) from public.access_changes
          where user_id = '${kiran.id}' and action = 'unban' and done_at is not null`) === "1";
  check("and the sign-in service is told", await until(lifted, 30));
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  // Half a minute after the last time he asked.
  psql(`update public.sms_sends set created_at = created_at - interval '31 seconds';
        update auth.users set confirmation_sent_at = confirmation_sent_at - interval '31 seconds'
        where id = '${kiran.id}'`);
  const again = await call("/auth/v1/otp", { body: { phone: kiran.phone } });
  check("he can ask for a code again", again.status === 200, again.body);
  const back = await call("/auth/v1/verify", {
    body: { type: "sms", phone: kiran.phone, token: await smsCode(kiran.phone) },
  });
  check("and sign in", Boolean(back.body?.access_token), back.body);

  // ---------------------------------------------------------------- feedback
  psql(`update public.venue_slots set starts_at = now() - interval '5 hours'
        where id = (select slot_id from public.dates where id = '${first.date}')`);
  const hers = await rpc(asha, "submit_feedback", {
    date_id: first.date,
    other_showed_up: true,
    meet_again: "yes",
    matched_profile: "yes",
    felt_safe: true,
  });
  check("she says yes to meeting again", hers.body?.both_yes === null, hers.body);
  const his = await rpc(ravi, "submit_feedback", {
    date_id: first.date,
    other_showed_up: true,
    meet_again: "yes",
    matched_profile: "mostly",
    felt_safe: true,
  });
  check("so does he, and both learn it", his.body?.both_yes === true, his.body);

  // ------------------------------------- under age, while a call for help is open
  const tara = await member("Tara", "woman");
  const vikram = await member("Vikram", "man");
  psql(`insert into public.verifications (user_id, provider, provider_ref, status, dob,
          completed_at, step)
        values ('${tara.id}', 'manual', 'e2e-${tara.digits}', 'passed', '1996-02-03', now(),
          'done')`);
  const third = bookedDate(tara, vikram, 40);
  psql(`update public.venue_slots set starts_at = now() - interval '20 minutes'
          where id = (select slot_id from public.dates where id = '${third.date}')`);
  await rpc(vikram, "send_message", {
    id: randomUUID(),
    conversation_id: third.conversation,
    body: "Where are you?",
  });
  await rpc(vikram, "checkin", { date_id: third.date, answer: "need_help" });
  const followed = (await rpc(vikram, "create_share_link", { date_id: third.date })).body;
  const shut = await rpc(officer, "admin_close_underage", {
    user_id: tara.id,
    reason: "Said on a call that she is nineteen.",
  });
  check("she is closed as under age while his call is open", shut.status === 200, shut.body);
  const reached = () =>
    psql(`select count(*) from public.access_changes
          where user_id = '${tara.id}' and action = 'erase_underage' and done_at is not null`) === "1";
  check("which the functions carry out", await until(reached, 30),
    psql(`select error from public.access_changes where user_id = '${tara.id}'`));
  const renewed = await call("/auth/v1/token?grant_type=refresh_token", {
    body: { refresh_token: tara.refreshToken },
  });
  check("she is out at once", renewed.status >= 400 &&
    psql(`select (banned_until > now())::text from auth.users where id = '${tara.id}'`) === "true",
    renewed.body);
  const kept = () =>
    psql(`select (select count(*) from public.date_checkins
                  where date_id = '${third.date}' and user_id = '${vikram.id}'
                    and escalated_at is not null and resolved_at is null)
          || ' ' || (select count(*) from public.messages where sender_id = '${vikram.id}'
                    and conversation_id = '${third.conversation}')`);
  check("his call for help and his message are still there", kept() === "1 1", kept());
  const friend = await rpc(null, "get_shared_date", { token: followed.url.split("/s/")[1] });
  check("and the link his friend follows", friend.body?.venue_name === "Lantern Cafe", friend.body);
  const open = (await rpc(officer, "admin_safety_queue")).body
    .find((i) => i.item === "checkin" && i.reporter?.id === vikram.id);
  check("and still in the officer's queue", Boolean(open), open);
  await rpc(officer, "admin_checkin_resolve", {
    checkin_id: open.id,
    outcome: "safe",
    note: "Spoke on the phone.",
  });
  check("the date still under way keeps her account a while",
    psql(`select public.erasure_is_held('${tara.id}')`) === "t");
  // Neither the date's hours nor the hour since closing can be waited for.
  psql(`update public.venue_slots set starts_at = now() - interval '13 hours'
          where id = (select slot_id from public.dates where id = '${third.date}')`);
  psql(`update public.profiles set erasing_at = now() - interval '2 hours'
          where id = '${tara.id}'`);
  psql("select public.invoke_edge_function('hard-delete')");
  const erased = await until(
    () => psql(`select count(*) from auth.users where id = '${tara.id}'`) === "0", 60, 1000);
  check("then the nightly run erases her", erased,
    psql("select status_code, content from net._http_response order by id desc limit 3"));
  check("with his call for help on record",
    psql(`select count(*) from public.audit_log where action = 'safety_incident_archived'
          and meta ->> 'reason' = 'need_help' and created_at > now() - interval '5 minutes'`) !== "0");

  // ----------------------------------------------------------- guessing codes
  const guess = () => rpc(null, "check_code", { code: "ZZZZZZZZ" });
  const wrong = await guess();
  check("a wrong code is refused",
    wrong.status === 400 && wrong.body?.message === "code_invalid", wrong);
  for (let i = 0; i < 29; i++) await guess();
  const limited = await guess();
  check("thirty wrong codes from one address is the limit",
    limited.status === 429 && limited.body?.message === "rate_limited", limited);
} finally {
  const ids = made.map((id) => `'${id}'`).join(",") || "null";
  const staffIds = staff.map((s) => `'${s.id}'`).join(",") || "null";
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        update public.app_config set value = '${siteBefore}' where key = 'site_url';
        update public.app_config set value = '${paymentsBefore}' where key = 'payments_enabled';
        delete from public.rate_limits where bucket in ('code', 'redeem');
        delete from public.blocked_phones where reason in ('banned', 'underage');
        delete from public.ops_alerts where kind in
          ('checkin_missed', 'checkin_help', 'report_p0', 'report_p1', 'reported_has_dates');
        delete from public.reports where reporter_id in (${ids}) or reported_id in (${ids});
        delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
        delete from public.venues where id = ${venue ? `'${venue}'` : "null"};
        delete from auth.users where id in (${ids}) or id in (${staffIds});`);
}
finish();
