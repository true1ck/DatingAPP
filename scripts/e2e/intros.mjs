// Introductions and notifications through a real local stack: a hand-picked
// pair from push to mutual yes, two answers at the same moment, private photos,
// the SMS and email fallbacks, 10,000 notifications through the FCM stand-in,
// and a sender killed half way. Takes a few minutes. Run with the local stack
// up: npm run e2e:intros
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { createPublicKey, randomUUID } from "node:crypto";
import {
  INTERNAL_API,
  check,
  client,
  container,
  finish,
  functionEnv,
  psql,
  received,
  signInByPhone,
  sleep,
  stackEnv,
  startFakes,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const FAKES = `http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}`;
const fakes = async (path, method = "GET", body) =>
  (await fetch(`${FAKES}${path}`, { method, body: body && JSON.stringify(body) })).json();
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
// A 1x1 JPEG.
const jpeg = Buffer.from(
  "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////" +
    "////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=",
  "base64",
);

async function until(read, seconds, every = 1000) {
  const stop = Date.now() + seconds * 1000;
  while (Date.now() < stop) {
    const value = await read();
    if (value) return value;
    await sleep(every);
  }
  return null;
}

const made = [];
const emails = [];
let uploaded = null;
const bulkMembers = "select id from auth.users where ltrim(phone, '+') like '910088%'";

async function member(name, gender) {
  const user = await signInByPhone(call);
  made.push(user);
  psql(`update public.profiles set first_name = '${name}', gender = '${gender}',
          interested_in = array['${gender === "woman" ? "man" : "woman"}']::public.gender[],
          birth_date = '1996-02-03', city_code = 'blr', onboarding_state = 'active',
          area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
        where id = '${user.id}';
        insert into public.consents (user_id, purpose, notice_version, granted)
        values ('${user.id}', 'core_service', public.cfg('consent_notice_version') #>> '{}', true);`);
  return user;
}

async function staff() {
  const email = `picker-${Date.now()}@e2e.test`;
  const password = randomUUID();
  const created = await call("/auth/v1/admin/users", {
    token: env.SECRET_KEY,
    headers: { apikey: env.SECRET_KEY },
    body: { email, password, email_confirm: true },
  });
  emails.push(email);
  psql(`insert into public.staff_roles (user_id, role) values ('${created.body.id}', 'reviewer')`);
  const signIn = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
  return { id: created.body.id, token: signIn.body.access_token };
}

const device = (user, token) =>
  rpc(user, "register_device", { fcm_token: token, platform: "android", app_version: "1.0.0" });
const phoneToken = (name) => `${name}-${randomUUID()}-${"x".repeat(30)}`;
/** Quiet hours would hold these back if the check ran at night. */
const sendNow = () =>
  psql("update public.notifications set scheduled_for = now() where sent_at is null");
/** What is due now: at night the earlier rows wait for the morning. */
const pending = (where = "true") =>
  Number(psql(`select count(*) from public.notifications
               where sent_at is null and channel in ('push', 'sms') and scheduled_for <= now()
                 and ${where}`));

/** A psql session of its own, for two transactions that overlap. */
function session() {
  const child = spawn("docker", ["exec", "-i", container("db"), "psql", "-U", "postgres",
    "-At", "-v", "ON_ERROR_STOP=1"]);
  let out = "";
  child.stdout.on("data", (chunk) => (out += chunk));
  child.stderr.on("data", (chunk) => (out += chunk));
  return {
    run: (sql) => child.stdin.write(`${sql}\n`),
    sees: (text) => until(() => out.includes(text) && out, 20, 100),
    close: () => new Promise((resolve) => {
      child.on("close", resolve);
      child.stdin.end();
    }),
  };
}

const sayYes = (user, intro) => `begin;
  select set_config('request.jwt.claims', '{"sub":"${user.id}","role":"authenticated"}', true);
  set local role authenticated;
  select 'answer=' || public.respond_to_intro('${intro}', 'yes')::text;`;

const callSender = (name = "push-send") =>
  call(`/functions/v1/${name}`, { headers: { "x-cron-secret": secrets.CRON_SECRET } });

const smsTemplate = () =>
  psql(`select coalesce(dlt_template_id, '') from public.notification_templates
        where kind = 'date_cancelled' and channel = 'sms'`);
const templateBefore = smsTemplate();

try {
  await startFakes();
  await fakes("/sent", "DELETE");
  // The token stand-in checks the signature against this key.
  const account = JSON.parse(Buffer.from(secrets.FCM_SERVICE_ACCOUNT, "base64").toString());
  await fakes("/google/keys", "POST", {
    public_key: createPublicKey(account.private_key).export({ type: "spki", format: "pem" }),
  });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret')`);

  const reviewer = await staff();
  const asha = await member("Asha", "woman");
  const ravi = await member("Ravi", "man");

  // Ravi keeps his photos private.
  const photo = randomUUID();
  uploaded = `${ravi.id}/checked/${photo}.jpg`;
  const stored = await call(`/storage/v1/object/photos/${uploaded}`, {
    token: env.SECRET_KEY,
    raw: jpeg,
    headers: { apikey: env.SECRET_KEY, "content-type": "image/jpeg" },
  });
  psql(`insert into public.photos (user_id, id, storage_path, position, moderation)
        values ('${ravi.id}', '${photo}', '${uploaded}', 0, 'approved');
        update public.profiles set private_photos = true where id = '${ravi.id}';`);
  check("his photo is stored", stored.status === 200, stored.body);

  const ashaPhone = phoneToken("asha");
  await device(asha, ashaPhone);
  await device(ravi, phoneToken("ravi"));
  await device(ravi, phoneToken("dead"));

  // ----------------------------------------------------------- the introduction
  const created = await rpc(reviewer, "admin_create_intro", {
    a_id: asha.id,
    b_id: ravi.id,
    note_for_a: "You both like long walks.",
    note_for_b: "You both cook on Sundays.",
  });
  check("a reviewer introduces them by hand", created.body?.status === "sent", created.body);
  const intro = created.body.intro_id;

  // Nothing here calls push-send: pg_cron does, signed, within a minute.
  sendNow();
  psql(`select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);
  const pushes = await until(async () => {
    const sent = await received("push");
    return sent.length >= 2 && sent;
  }, 90);
  check("both phones are told by the schedule", pushes?.length === 2, pushes);
  const hers = pushes?.find((m) => m.to === ashaPhone)?.message;
  check("the push names a route and the row",
    hers?.data.kind === "weekly_drop" && hers.data.route === "/intros" &&
      /^[0-9a-f-]{36}$/.test(hers.data.notification_id) && hers.notification.title, hers);
  check("the database's request queue never held the secret",
    psql(`select count(*) from net.http_request_queue
          where headers::text like '%${secrets.CRON_SECRET}%'`) === "0");
  const dead = await until(() =>
    psql(`select count(*) from public.devices where user_id = '${ravi.id}'`) === "1", 20);
  check("his dead token is forgotten", dead);

  // ------------------------------------------------- what each of them can see
  const week = (await rpc(asha, "get_week_intros")).body;
  const card = week?.intros?.[0];
  check("she sees one open introduction",
    week?.intros?.length === 1 && card.status === "open" && card.other.first_name === "Ravi" &&
      card.note === "You both like long walks.", week);
  const locked = (await rpc(asha, "get_profile", { user_id: ravi.id })).body;
  check("his private photo is locked", locked?.photos?.[0]?.locked === true &&
    locked.photos[0].path === null, locked);
  const sign = () =>
    call(`/storage/v1/object/sign/photos/${uploaded}`, {
      token: asha.token,
      body: { expiresIn: 60 },
    });
  check("and Storage refuses it too", (await sign()).status >= 400);

  const first = (await rpc(ravi, "respond_to_intro", {
    intro_id: intro,
    kind: "yes",
    note: "Marmalade and long walks",
  })).body;
  check("his yes waits for hers", first?.status === "waiting", first);
  const unlocked = (await rpc(asha, "get_profile", { user_id: ravi.id })).body;
  check("his yes unlocks the photo for her",
    unlocked?.photos?.[0]?.path === uploaded &&
      unlocked.intro.their_yes_hint?.note === "Marmalade and long walks", unlocked);
  check("in Storage as well", (await sign()).status === 200);

  const mutual = (await rpc(asha, "respond_to_intro", { intro_id: intro, kind: "yes" })).body;
  check("her yes makes it mutual, with a date",
    mutual?.status === "mutual" && /^[0-9a-f-]{36}$/.test(mutual.date_id), mutual);
  sendNow();
  await callSender();
  const all = await received("push");
  const toHim = all.find((m) => m.message.data.kind === "intro_mutual");
  check("he is told, with where to go",
    toHim?.message.data.route === `/dates/book/${intro}` &&
      toHim.message.notification.title === "Asha said yes too", toHim);
  check("and no push carries anyone's note",
    !/Marmalade|long walks|Sundays/i.test(JSON.stringify(all)), all);

  const list = (await rpc(asha, "get_notifications")).body;
  check("her list has both", list?.map((n) => n.kind).join(",") === "intro_mutual,weekly_drop", list);
  const read = (await rpc(asha, "mark_notifications_read")).body;
  check("and can be marked read", read?.unread === 0, read);

  // --------------------------------------------- two answers at the same moment
  const meera = await member("Meera", "woman");
  const arjun = await member("Arjun", "man");
  const second = (await rpc(reviewer, "admin_create_intro", {
    a_id: meera.id,
    b_id: arjun.id,
    note_for_a: "For Meera.",
    note_for_b: "For Arjun.",
  })).body.intro_id;
  const one = session();
  const two = session();
  one.run(sayYes(meera, second));
  await one.sees("answer=");
  // Meera's transaction is still open and holds the introduction.
  two.run(sayYes(arjun, second));
  const blocked = await until(() =>
    psql(`select count(*) from pg_stat_activity
          where wait_event_type = 'Lock' and query like '%respond_to_intro(''${second}''%'`) === "1",
    10, 100);
  check("the second answer waits for the first", blocked);
  one.run("commit;");
  const after = await two.sees("answer=");
  two.run("commit;");
  await Promise.all([one.close(), two.close()]);
  check("and then sees that it is mutual", after?.includes('"status": "mutual"'), after);
  const dates = () => psql(`select count(*) || ',' || (select status from public.introductions
    where id = '${second}') from public.dates where intro_id = '${second}'`);
  check("there is exactly one date", dates() === "1,mutual", dates());

  // ------------------------------------------------------------ SMS and email
  psql(`update public.notification_templates set dlt_template_id = 'local-cancel-template'
        where kind = 'date_cancelled' and channel = 'sms'`);
  await rpc(asha, "unregister_device", { fcm_token: ashaPhone });
  psql(`select public.enqueue_notification('${asha.id}', 'date_cancelled',
          '{"date_id":"${mutual.date_id}"}', 'push', now(), true)`);
  await callSender();
  const text = await until(async () =>
    (await received("sms")).find((m) => m.templateId === "local-cancel-template"), 20);
  check("with no phone registered, what matters goes by SMS", text?.to === asha.phone, text);

  psql(`update public.private_details set email = 'asha-${Date.now()}@example.test'
        where user_id = '${asha.id}';
        select public.enqueue_notification('${asha.id}', 'date_booked',
          '{"date_id":"${mutual.date_id}","name":"Ravi","time":"Saturday at 7 pm"}',
          'email', now(), true);`);
  await callSender("email-send");
  const mail = await until(async () =>
    (await received("email")).find((m) => m.subject === "You're meeting Ravi"), 20);
  check("email goes through the email provider", mail?.to?.[0]?.startsWith("asha-"), mail);

  const refused = await call("/functions/v1/push-send");
  check("a member or stranger can't run the sender", refused.status === 401, refused.body);
  const forged = await call("/functions/v1/push-send", {
    headers: { "x-cron-signature": `${Math.floor(Date.now() / 1000)}.${"0".repeat(64)}` },
  });
  check("nor with a made-up signature", forged.status === 401, forged.body);

  // ----------------------------------------------------------- 10,000 at once
  psql(`insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
        select gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated',
               'authenticated', '910088' || lpad(n::text, 6, '0'), now()
        from generate_series(1, 1000) as n;
        insert into public.devices (user_id, fcm_token, platform)
        select id, 'bulk-' || id, 'android' from auth.users
        where ltrim(phone, '+') like '910088%';`);
  const enqueue = (per) =>
    psql(`select count(public.enqueue_notification(u.id, 'weekly_drop', '{}', 'push', now(), true))
          from (${bulkMembers}) as u, generate_series(1, ${per})`);
  await fakes("/sent", "DELETE");
  // A response as slow as a real one, so the numbers mean something.
  await fakes("/fcm/settings", "POST", { delay_ms: 50 });
  check("10,000 are queued", enqueue(10) === "10000");
  const started = Date.now();
  const since = new Date().toISOString();
  const drained = await until(() => pending() === 0, 300, 2000);
  const seconds = Math.round((Date.now() - started) / 1000);
  const counts = await fakes("/pushes");
  console.log(`     10,000 drained in ${seconds} s`);
  check("they drain within five minutes, from the schedule alone", drained && seconds < 300,
    { seconds, left: pending() });
  check("each was delivered once", counts.distinct === 10000 && counts.total === 10000,
    { ...counts, repeated: counts.repeated.length });
  const log = spawnSync("docker", ["logs", "--since", since, container("edge_runtime")],
    { encoding: "utf8" });
  check("no run hit the runtime's CPU limit",
    !`${log.stdout}${log.stderr}`.includes("CPU time hard limit"), "see docker logs");

  // ---------------------------------------------- a sender killed half way
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        delete from public.notifications where user_id in (${bulkMembers});`);
  await fakes("/sent", "DELETE");
  await fakes("/fcm/settings", "POST", { delay_ms: 250 });
  enqueue(1);
  const running = callSender().catch(() => null);
  await until(async () => (await fakes("/pushes")).distinct >= 100, 30, 100);
  execFileSync("docker", ["restart", "-t", "0", container("edge_runtime")]);
  await running;
  const recorded = new Set(psql(`select id from public.notifications
    where sent_at is not null and user_id in (${bulkMembers})`).split("\n").filter(Boolean));
  check("it died with work left", recorded.size > 0 && recorded.size < 1000, recorded.size);
  await until(async () => (await call("/functions/v1/purge-files")).status === 401, 60);
  check("claimed rows are left alone meanwhile",
    pending("claimed_at is not null") > 0 &&
      JSON.parse(psql("select public.claim_push()")).every((r) => !recorded.has(r.id)));
  // As if the three minutes had passed.
  psql(`update public.notifications set claimed_at = now() - interval '4 minutes'
        where sent_at is null`);
  await fakes("/fcm/settings", "POST", { delay_ms: 0 });
  await until(async () => (await callSender()).status === 200 && pending() === 0, 60);
  const resumed = await fakes("/pushes");
  const twice = resumed.repeated.filter((id) => recorded.has(id));
  check("after the claim expires the rest go out", resumed.distinct === 1000 && pending() === 0,
    { ...resumed, repeated: resumed.repeated.length, left: pending() });
  console.log(`     ${recorded.size} recorded before the kill; ` +
    `${resumed.repeated.length} in flight at that moment were sent again`);
  check("and nothing recorded is sent twice", twice.length === 0, twice);
} finally {
  await fakes("/fcm/settings", "POST", { delay_ms: 0 }).catch(() => null);
  const ids = made.map((m) => `'${m.id}'`).join(",") || "null";
  const staffEmails = emails.map((e) => `'${e}'`).join(",") || "null";
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        update public.notification_templates set dlt_template_id = nullif('${templateBefore}', '')
        where kind = 'date_cancelled' and channel = 'sms';
        set storage.allow_delete_query = 'true';
        delete from storage.objects where name = '${uploaded}';
        delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
        delete from auth.users where id in (${ids}) or email in (${staffEmails})
          or ltrim(phone, '+') like '910088%';`);
}
finish();
