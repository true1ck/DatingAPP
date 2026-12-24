// Asking for a sign-in code through the real stack, at the address the proxy
// sends /auth/v1/otp to: as the app asks (an account wanted) and as the
// website's /delete-account does (none wanted). Nothing the asker sees, then or
// later, may tell a number with an account from one without, or a blocked one.
// Run with the local stack up: npm run e2e:phone
import { createHmac, randomInt } from "node:crypto";
import {
  check,
  finish,
  functionEnv,
  psql,
  received,
  sleep,
  stackEnv,
  startFakes,
  until,
} from "./lib.mjs";

const env = stackEnv();
const secret = functionEnv().PHONE_HASH_SECRET;
const hmac = (value) => createHmac("sha256", secret).update(value).digest("hex");

async function post(path, body, headers = {}) {
  const response = await fetch(`${env.API_URL}${path}`, {
    method: "POST",
    headers: { apikey: env.PUBLISHABLE_KEY, "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
  });
  // The seconds left to wait differ by when it is asked.
  return `${response.status} ${(await response.text()).replace(/after \d+ seconds/, "after N seconds")}`;
}

const made = [];
let addresses = 0;
const freshAddress = () => `198.51.100.${++addresses}`;

/** A number living one of the lives that must look alike. */
async function number(life) {
  const digits = `9198${String(randomInt(1e8)).padStart(8, "0")}`;
  const phone = `+${digits}`;
  if (life === "member" || life === "banned") {
    const response = await fetch(`${env.API_URL}/auth/v1/admin/users`, {
      method: "POST",
      headers: {
        apikey: env.SECRET_KEY,
        authorization: `Bearer ${env.SECRET_KEY}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ phone: digits, phone_confirm: true }),
    });
    made.push((await response.json()).id);
  }
  if (life === "banned" || life === "refused as under age") {
    psql(`insert into public.blocked_phones (phone_hash, reason, expires_at)
          values ('${hmac(phone)}', '${life === "banned" ? "banned" : "underage"}',
                  now() + interval '90 days')`);
  }
  if (life === "banned") {
    psql(`update auth.users set banned_until = now() + interval '100 years'
          where phone = '${digits}'`);
  }
  return { digits, phone };
}

const LIVES = ["member", "unknown", "banned", "refused as under age"];

const ask = (who, how, address) =>
  post("/functions/v1/auth-otp", { phone: who.phone, create_user: how === "app" },
    { "x-forwarded-for": address });

/** Half a minute on, for the database's count and for Auth's. */
async function wait() {
  await sleep(1500);
  psql(`update public.sms_sends set created_at = created_at - interval '31 seconds';
        update auth.users set confirmation_sent_at = confirmation_sent_at - interval '31 seconds'
        where confirmation_sent_at is not null;`);
}

const counted = (who, address) =>
  psql(`select (select count(*) from public.sms_sends where number_hash = '${hmac(`sms:${who.phone}`)}')
          || ' for the number, ' ||
        (select count(*) from public.sms_sends where ip_hash = '${hmac(`ip:${address}`)}')
          || ' for the address, ' || (select count(*) from public.sms_sends) || ' today'`);

const texts = async (who) => (await received("sms")).filter((m) => m.to === who.phone).length;

/** The same requests about a number of each life: what each was told and left behind. */
async function alike(name, steps) {
  const seen = {};
  const sent = {};
  for (const life of LIVES) {
    psql("delete from public.sms_sends");
    const who = await number(life);
    const address = freshAddress();
    const answers = [];
    for (const step of steps) {
      if (step === "wait") await wait();
      else answers.push(await ask(who, step, address));
    }
    await sleep(1500);
    seen[life] = { answers, left: counted(who, address) };
    sent[life] = await texts(who);
  }
  check(`${name}: every life is answered and counted alike`,
    LIVES.every((life) => JSON.stringify(seen[life]) === JSON.stringify(seen.member)), seen);
  return { seen: seen.member, sent };
}

const saved = psql(`select string_agg(key || '=' || value::text, ';') from public.app_config
  where key in ('sms_daily_cap', 'sms_ip_hourly_cap', 'sms_member_share_percent')`);
const setting = (key, value) =>
  psql(`update public.app_config set value = '${value}' where key = '${key}'`);

try {
  await startFakes();

  const app = await alike("the app, again and again",
    ["app", "app", "wait", "app", "wait", "app", "wait", "app", "wait", "app", "wait", "app"]);
  check("the number runs out after five", /429 .*in an hour/.test(app.seen.answers.at(-1)),
    app.seen.answers);
  check("only numbers that aren't blocked are texted",
    app.sent.member === 5 && app.sent.unknown === 5 && app.sent.banned === 0 &&
      app.sent["refused as under age"] === 0, app.sent);

  const web = await alike("the website", ["web", "web", "wait", "web", "wait", "web"]);
  check("the website texts only an account that isn't blocked",
    web.sent.member === 3 && web.sent.unknown === 0 && web.sent.banned === 0, web.sent);
  await alike("the website, then the app at once",
    ["web", "app", "app", "wait", "app", "web"]);
  await alike("the app, then the website", ["app", "web", "wait", "web", "app"]);

  // Someone else's five for a number leave its owner's codes alone.
  const owners = {};
  for (const life of LIVES) {
    psql("delete from public.sms_sends");
    const who = await number(life);
    const stranger = freshAddress();
    const answers = [];
    for (let i = 0; i < 6; i++) {
      answers.push(await ask(who, "web", stranger));
      await wait();
    }
    const before = await texts(who);
    const owner = freshAddress();
    answers.push(await ask(who, "app", owner));
    await sleep(1500);
    owners[life] = { answers, left: counted(who, owner), more: (await texts(who)) - before };
  }
  const answered = (life) => JSON.stringify([owners[life].answers, owners[life].left]);
  check("another address's requests are answered and counted alike",
    LIVES.every((life) => answered(life) === answered("member")), owners);
  check("and don't use up the owner's code",
    owners.member.more === 1 && owners.unknown.more === 1, owners);

  // All of an IPv6 /64 is one address.
  psql("delete from public.sms_sends");
  const one = await number("unknown");
  await ask(one, "app", "2001:db8:7:7::1");
  await wait();
  await ask(one, "app", "2001:db8:7:7:aaaa:bbbb:cccc:dddd");
  await sleep(1500);
  check("an IPv6 line counts as one address, whichever of its own it uses",
    psql(`select count(*) from public.sms_sends
          where ip_hash = '${hmac("ip:2001:db8:7:7::/64")}'`) === "2",
    psql("select ip_hash, number_hash from public.sms_sends"));

  // Only what a code request needs is passed on.
  const extras = {
    data: { note: "not for keeping" },
    channel: "whatsapp",
    code_challenge: "a".repeat(43),
    code_challenge_method: "s256",
  };
  const withMore = {};
  for (const life of LIVES) {
    psql("delete from public.sms_sends");
    const who = await number(life);
    withMore[life] = await post("/functions/v1/auth-otp",
      { phone: who.phone, create_user: true, ...extras },
      { "x-forwarded-for": freshAddress() });
    if (life === "unknown") {
      check("what an asker adds is not kept with the account",
        psql(`select count(*) from auth.users where phone = '${who.digits}'
              and not coalesce(raw_user_meta_data ? 'note', false)`) === "1");
    }
  }
  check("and changes no answer",
    LIVES.every((life) => withMore[life] === withMore.member) && /^200 /.test(withMore.member),
    withMore);
  const long = await post("/functions/v1/auth-otp",
    { phone: (await number("unknown")).phone, data: { note: "x".repeat(20_000) } });
  check("a long request is refused", /^400 /.test(long), long);

  const took = [];
  for (const how of ["app", "web"]) {
    psql("delete from public.sms_sends");
    for (const life of LIVES) {
      const who = await number(life);
      const start = Date.now();
      await ask(who, how, freshAddress());
      took.push(Date.now() - start);
    }
  }
  check("no request is answered in under a second", Math.min(...took) >= 1000, took);

  // An address that has used its hour, and then asks about a number.
  setting("sms_ip_hourly_cap", 2);
  const atLimit = {};
  for (const life of LIVES) {
    psql("delete from public.sms_sends");
    const address = freshAddress();
    psql(`insert into public.sms_sends (ip_hash, provider)
          select '${hmac(`ip:${address}`)}', 'msg91' from generate_series(1, 2)`);
    const who = await number(life);
    const answers = [];
    for (let i = 0; i < 7; i++) {
      answers.push(await ask(who, "app", address));
      await wait();
    }
    atLimit[life] = { answers, left: counted(who, address), texts: await texts(who) };
  }
  check("from an address at its limit every number gets the same answer, again and again",
    LIVES.every((life) => JSON.stringify(atLimit[life]) === JSON.stringify(atLimit.member)) &&
      atLimit.member.answers.every((a) => /429 .*this network/.test(a)), atLimit);
  setting("sms_ip_hourly_cap", 100);

  // New numbers' part of the day used up: two of four.
  setting("sms_daily_cap", 4);
  setting("sms_member_share_percent", 50);
  const full = {};
  for (const life of LIVES) {
    psql(`delete from public.sms_sends;
          insert into public.sms_sends (provider) select 'msg91' from generate_series(1, 2)`);
    const who = await number(life);
    const address = freshAddress();
    const answers = [await ask(who, "app", address)];
    await wait();
    answers.push(await ask(who, "web", address));
    await sleep(1500);
    full[life] = { answers, left: counted(who, address), texts: await texts(who) };
  }
  const told = (life) => JSON.stringify([full[life].answers, full[life].left]);
  check("with new numbers' part used, every number is told a code was sent",
    LIVES.every((life) => told(life) === told("member")) &&
      full.member.answers.every((a) => a.startsWith("200 ")), full);
  check("and only the member is texted",
    full.member.texts === 2 && full.unknown.texts === 0 && full.banned.texts === 0, full);
  check("staff are told",
    psql(`select severity from public.ops_alerts
          where kind = 'sms_newcomers_full' and resolved_at is null`) === "p0",
    psql("select kind, severity from public.ops_alerts where kind like 'sms%'"));

  // A wrong code, asked for the way a client library asks.
  const version = { "x-supabase-api-version": "2024-01-01" };
  const wrong = {};
  for (const life of LIVES) {
    const who = await number(life);
    wrong[life] = await post("/functions/v1/auth-verify",
      { type: "sms", phone: who.phone, token: "000000" }, version);
  }
  check("a wrong code is worded the same whoever's number it is",
    LIVES.every((life) => wrong[life] === wrong.unknown) && /otp_expired/.test(wrong.unknown),
    wrong);

  // The right code still signs in.
  psql("delete from public.sms_sends");
  setting("sms_daily_cap", 500);
  const owner = await number("unknown");
  await ask(owner, "app", freshAddress());
  const code = await until(async () =>
    (await received("sms")).findLast((m) => m.to === owner.phone)?.variables.otp, 10);
  const signedIn = await post("/functions/v1/auth-verify",
    { type: "sms", phone: owner.phone, token: code });
  check("the code that was texted signs in", /access_token/.test(signedIn), signedIn);
  made.push(psql(`select id from auth.users where phone = '${owner.digits}'`));
} finally {
  for (const pair of saved.split(";")) {
    const [key, value] = pair.split("=");
    setting(key, value);
  }
  // The alerts raised here would be counted by a later journey.
  psql(`delete from public.sms_sends;
        delete from public.ops_alerts where kind like 'sms%';
        delete from public.blocked_phones;
        delete from auth.users where phone like '9198%' and not exists (
          select 1 from public.profiles p where p.id = users.id and p.onboarding_state <> 'phone_verified');`);
  for (const id of made) psql(`delete from auth.users where id = '${id}'`);
}
finish();
