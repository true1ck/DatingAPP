// An event through a real local stack with the real engine: the owner vets a
// host and invites them, the host makes an event with a picture, staff approve
// it, members take places (one waits), check in at the door, see each other and
// pick, and the mutual picks are introduced. Also a second host who can see
// none of it, and a cancellation. Takes about a minute. Run with the local
// stack up: npm run e2e:event
import { execFileSync, spawn } from "node:child_process";
import { createPublicKey, randomInt, randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import {
  INTERNAL_API,
  check,
  client,
  finish,
  functionEnv,
  photo,
  psql,
  received,
  setUpMember,
  signInByPhone,
  sleep,
  stackEnv,
  staffUser,
  startFakes,
  until,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const FAKES = `http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}`;
const fakes = async (path, method = "GET", body) =>
  (await fetch(`${FAKES}${path}`, { method, body: body && JSON.stringify(body) })).json();
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
const upload = (who, bucket, path) =>
  call(`/storage/v1/object/${bucket}/${path}`, {
    token: who.token,
    raw: photo,
    headers: { "content-type": "image/jpeg" },
  });
const fetchPhoto = (who, path) =>
  fetch(`${env.API_URL}/storage/v1/object/authenticated/photos/${path}`, {
    headers: { apikey: env.PUBLISHABLE_KEY, authorization: `Bearer ${who.token}` },
  });

const engineDir = fileURLToPath(new URL("../../services/engine", import.meta.url));
const venv = `${engineDir}/.venv/bin/python`;
// Where the local functions look for the engine.
const ENGINE_PORT = new URL(secrets.ENGINE_URL || "http://127.0.0.1:8100").port || "8100";
const python = process.env.ENGINE_PYTHON ?? (existsSync(venv) ? venv : "python3");
const enginePassword = randomUUID();
const engineEnv = {
  ...process.env,
  DATABASE_URL: Object.assign(new URL(env.DB_URL), {
    username: "mila_engine",
    password: enginePassword,
  }).href,
  ENGINE_SECRET: secrets.ENGINE_SECRET,
  ANTHROPIC_API_KEY: "",
};

const members = [];
const accounts = [];
const partners = [];
const paths = [];
let venue = null;
let server = null;
const siteBefore = psql("select value::text from public.app_config where key = 'site_url'");

async function member(name, gender) {
  const user = await signInByPhone(call);
  members.push(user.id);
  setUpMember(user.id, name, gender);
  await rpc(user, "register_device", {
    fcm_token: `${name}-${randomUUID()}-${"x".repeat(30)}`,
    platform: "android",
    app_version: "1.0.0",
  });
  // An approved picture, stored as the upload function would.
  const picture = `${user.id}/checked/${randomUUID()}.jpg`;
  await call(`/storage/v1/object/photos/${picture}`, {
    token: env.SECRET_KEY,
    raw: photo,
    headers: { apikey: env.SECRET_KEY, "content-type": "image/jpeg" },
  });
  psql(`insert into public.photos (user_id, id, storage_path, position, moderation, width, height)
        values ('${user.id}', gen_random_uuid(), '${picture}', 0, 'approved', 16, 20)`);
  paths.push(["photos", picture]);
  return { ...user, name, picture };
}

/** A partner login, the way it is really made: an invitation and its link. */
async function invitePartner(owner, partnerId) {
  const email = `host-${randomInt(1e9)}@e2e.test`;
  const invited = await call("/functions/v1/admin-invite-user", {
    token: owner.token,
    body: { email, kind: "partner", partner_id: partnerId },
  });
  const mail = (await received("email")).findLast((m) => m.to.includes(email));
  const link = invited.body?.link ?? mail?.text.match(/http\S+token_hash=\S+/)?.[0];
  const token = link && new URL(link).searchParams.get("token_hash");
  const opened = await call("/functions/v1/auth-verify", {
    body: { type: "magiclink", token_hash: token },
  });
  if (!opened.body?.access_token) {
    throw new Error(`no partner sign-in: ${JSON.stringify([invited.body, opened.body])}`);
  }
  accounts.push(opened.body.user.id);
  return { id: opened.body.user.id, token: opened.body.access_token };
}

const callSender = () =>
  call("/functions/v1/push-send", { headers: { "x-cron-secret": secrets.CRON_SECRET } });
/** Quiet hours would hold these back if the check ran at night. */
const pushed = async (kind) => {
  psql("update public.notifications set scheduled_for = now() where sent_at is null");
  await callSender();
  return (await received("push")).filter((m) => m.message.data.kind === kind);
};

const at = (hours) => new Date(Date.now() + hours * 3_600_000).toISOString();
/** The clock can't be wound, so the event is moved instead. */
const move = (eventId, startsIn) =>
  psql(`update public.events set starts_at = now() + interval '${startsIn}',
        ends_at = now() + interval '${startsIn}' + interval '3 hours' where id = '${eventId}'`);

try {
  await startFakes();
  await fakes("/sent", "DELETE");
  const account = JSON.parse(Buffer.from(secrets.FCM_SERVICE_ACCOUNT, "base64").toString());
  await fakes("/google/keys", "POST", {
    public_key: createPublicKey(account.private_key).export({ type: "spki", format: "pem" }),
  });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');
        update public.app_config set value = '"https://mila.example"' where key = 'site_url';`);

  // ----------------------------------------------------------------- the host
  const owner = await staffUser(call, env, "owner");
  const reviewer = await staffUser(call, env, "reviewer");
  accounts.push(owner.id, reviewer.id);
  const newPartner = async (name) => {
    const made = await rpc(owner, "admin_partner_save", {
      partner: { name, kind: "run_club", city_code: "blr", contact_email: "host@e2e.test" },
    });
    if (made.status !== 200) throw new Error(JSON.stringify(made.body));
    partners.push(made.body.id);
    return made.body.id;
  };
  const club = await newPartner("Event Runners");
  const vetted = await rpc(owner, "admin_partner_vet", {
    partner_id: club,
    checklist: {
      video_call: true,
      two_references: true,
      venue_permission: true,
      code_of_conduct: true,
      note: "Spoke on video",
    },
  });
  check("the owner adds and vets a host", vetted.body?.live === true, vetted.body);
  const host = await invitePartner(owner, club);
  const rival = await invitePartner(owner, await newPartner("Other Hosts"));
  const board = await rpc(host, "partner_dashboard");
  check("the invited host signs in to their dashboard",
    board.body?.partner?.name === "Event Runners" && board.body.upcoming.length === 0 &&
      board.body.referral === null, board.body);

  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  venue = (await rpc(owner, "admin_venue_save", {
    venue: { name: "Event Cafe", address: "9 Park Road", city_code: "blr", area_id: area },
  })).body.id;

  // ---------------------------------------------------------------- the event
  const form = {
    title: "E2E Morning Run",
    description: "Five easy kilometres, then coffee.",
    starts_at: at(72),
    ends_at: at(75),
    venue_id: venue,
    capacity: 4,
    price_paise: 20000,
  };
  const bad = await rpc(host, "partner_event_save", {
    event: { ...form, title: "x", capacity: 1 },
    submit: true,
  });
  check("a bad form says which fields",
    bad.body?.message === "invalid_event" &&
      JSON.stringify(JSON.parse(bad.body.hint)) === '["capacity","title"]', bad.body);
  const draft = await rpc(host, "partner_event_save", { event: form, submit: false });
  check("the host saves a draft", draft.body?.status === "draft", draft.body);
  const eventId = draft.body.event_id;

  const picture = `${eventId}/${randomUUID()}.jpg`;
  check("another host can't add a picture to it",
    (await upload(rival, "event-assets", picture)).status >= 400);
  const stored = await upload(host, "event-assets", picture);
  check("the host can", stored.status === 200, stored.body);
  paths.push(["event-assets", picture]);
  const submitted = await rpc(host, "partner_event_save", {
    event: { event_id: eventId, image_path: picture },
    submit: true,
  });
  check("and sends it for approval", submitted.body?.status === "waiting_approval",
    submitted.body);

  const queue = await rpc(reviewer, "admin_events_queue");
  check("staff see it waiting",
    queue.body?.some((e) => e.event_id === eventId && e.partner.name === "Event Runners"),
    queue.body);

  const asha = await member("Asha", "woman");
  const meera = await member("Meera", "woman");
  const ravi = await member("Ravi", "man");
  const kiran = await member("Kiran", "man");
  const dev = await member("Dev", "man");
  const before = await rpc(asha, "list_events");
  check("members see nothing before approval",
    !before.body.upcoming.some((e) => e.event_id === eventId), before.body);
  const approved = await rpc(reviewer, "admin_event_decide", {
    event_id: eventId,
    decision: "approve",
  });
  check("approved", approved.body?.status === "live", approved.body);

  const listed = (await rpc(asha, "list_events")).body.upcoming.find((e) => e.event_id === eventId);
  check("now it is listed, with host and café",
    listed?.host === "Event Runners" && listed.venue.name === "Event Cafe" &&
      listed.spots_left === 4 && listed.my_rsvp === null && listed.picks === null, listed);
  const image = await fetch(listed.image_url);
  check("its picture's address is public and works",
    image.status === 200 && image.headers.get("content-type") === "image/jpeg",
    { url: listed.image_url, status: image.status });

  // ----------------------------------------------------------------- tickets
  const take = async (who, going = true, id = eventId) =>
    (await rpc(who, "rsvp_event", { event_id: id, going })).body;
  await take(ravi);
  await take(kiran);
  const third = await take(dev);
  check("with half the places for women, the third man waits",
    third.my_rsvp?.status === "waitlisted" && third.my_rsvp.ticket_code === null, third);
  const hers = await take(asha);
  check("a woman gets a ticket",
    hers.my_rsvp.status === "going" && hers.my_rsvp.ticket_code.length === 12, hers);
  await take(meera);
  await take(ravi, false);
  const promoted = (await rpc(dev, "get_event", { event_id: eventId })).body;
  check("a man leaves and the waiting man is in", promoted.my_rsvp.status === "going", promoted);
  const spot = await until(async () => (await pushed("event_spot"))[0], 30);
  check("with a push that opens the event",
    spot?.message.data.route === `/events/${eventId}`, spot);

  // ------------------------------------------------------------------ the door
  move(eventId, "1 hour");
  const guests = (await rpc(host, "partner_guest_list", { event_id: eventId })).body;
  check("the guest list has first names and references only",
    guests.length === 4 && guests.every((g) => g.guest_ref && g.first_name && g.verified) &&
      !JSON.stringify(guests).includes(asha.id), guests);
  const ticket = async (who) =>
    (await rpc(who, "get_event", { event_id: eventId })).body.my_rsvp.ticket_code;
  const code = await ticket(asha);
  const enter = async (value, who = host) =>
    (await rpc(who, "partner_check_in", { event_id: eventId, ticket_code: value })).body;
  const first = await enter(code);
  check("the host checks her in", first.first_name === "Asha" && first.already === false, first);
  const second = await enter(code);
  check("twice says already",
    second.already === true && second.checked_in_at === first.checked_in_at, second);
  check("a made-up code is refused", (await enter("not-a-ticket")).message === "ticket_invalid");
  check("another host can't work this door",
    (await enter(code, rival)).message === "not_found");
  for (const who of [meera, kiran]) await enter(await ticket(who));

  const snoop = await Promise.all([
    rpc(rival, "partner_guest_list", { event_id: eventId }),
    rpc(rival, "partner_event_cancel", { event_id: eventId, reason: "Not mine" }),
    rpc(rival, "partner_events_list"),
    call(`/rest/v1/events?select=id&id=eq.${eventId}`, { method: "GET", token: rival.token }),
    call(`/rest/v1/event_rsvps?select=event_id`, { method: "GET", token: rival.token }),
    call("/storage/v1/object/list/event-assets", {
      token: rival.token,
      body: { prefix: eventId },
    }),
  ]);
  check("another host learns nothing about it",
    snoop[0].body.message === "not_found" && snoop[1].body.message === "not_editable" &&
      snoop[2].body.length === 0 && snoop[3].body.length === 0 && snoop[4].body.length === 0 &&
      (snoop[5].body.length === 0 || snoop[5].status >= 400), snoop.map((r) => r.body));

  // ------------------------------------------------------------------- picks
  const early = await rpc(asha, "get_event_people", { event_id: eventId });
  check("picks wait for the end", early.body.message === "picks_closed", early.body);
  check("until then a stranger's picture is closed",
    (await fetchPhoto(asha, kiran.picture)).status >= 400);
  move(eventId, "-4 hours");
  psql("select public.event_clock()");
  const opened = await until(async () => (await pushed("picks_open"))[0], 30);
  check("those who came are told picks are open",
    opened?.message.data.route === `/events/${eventId}/picks`, opened);

  const people = (await rpc(asha, "get_event_people", { event_id: eventId })).body;
  check("she sees who else came, not those who didn't",
    people.map((p) => p.person.first_name).sort().join() === "Kiran,Meera" &&
      people.every((p) => p.person.photo?.locked === false && !p.picked), people);
  const seen = await fetchPhoto(asha, kiran.picture);
  check("and can fetch their picture", seen.status === 200, seen.status);
  const back = await fetchPhoto(kiran, asha.picture);
  check("and they hers", back.status === 200, back.status);
  check("someone who didn't come sees nothing",
    (await fetchPhoto(dev, asha.picture)).status >= 400 &&
      (await rpc(dev, "get_event_people", { event_id: eventId })).body.message === "not_attended");

  const pick = async (who, ...picked) =>
    (await rpc(who, "submit_event_picks", { event_id: eventId, picked_ids: picked })).body;
  check("picking someone who didn't come is refused",
    (await pick(asha, dev.id)).message === "invalid_pick");
  check("she picks", (await pick(asha, kiran.id)).saved === 1);
  await pick(kiran, asha.id);
  await pick(meera, kiran.id);

  // ----------------------------------------------- picks close, the engine runs
  const schedule = psql("select schedule from cron.job where jobname = 'event-runs'");
  check("the schedule looks for closed picks every quarter hour", schedule === "*/15 * * * *",
    schedule);
  psql(`alter role mila_engine password '${enginePassword}'`);
  server = spawn(
    python,
    ["-m", "uvicorn", "mila_engine.api:create_app", "--factory", "--host", "0.0.0.0",
      "--port", ENGINE_PORT],
    { cwd: engineDir, env: engineEnv, stdio: ["ignore", "ignore", "inherit"] },
  );
  const up = await until(
    () => fetch(`http://127.0.0.1:${ENGINE_PORT}/health`).then((r) => r.ok, () => false), 60, 1000);
  if (!up) throw new Error("the engine did not start");
  move(eventId, "-52 hours");
  psql("select public.start_event_runs()");
  const intro = await until(() => psql(`select id from public.introductions
    where source = 'event' and status = 'sent'
      and a_id = least('${asha.id}'::uuid, '${kiran.id}'::uuid)
      and b_id = greatest('${asha.id}'::uuid, '${kiran.id}'::uuid)`), 90, 1000);
  check("the mutual picks are introduced", Boolean(intro),
    psql("select status, error from public.match_runs where kind = 'event'"));
  check("and nobody else",
    psql(`select count(*) from public.introductions where source = 'event'
          and a_id in ('${meera.id}', '${asha.id}', '${kiran.id}')`) === "1");
  const week = (await rpc(asha, "get_week_intros")).body;
  check("it is in her introductions",
    week.intros.some((i) => i.other.first_name === "Kiran"), week);
  const told = await until(async () => (await pushed("event_match")).length === 2 && true, 30);
  check("and both are told", Boolean(told));
  const after = (await rpc(host, "partner_events_list")).body.find((e) => e.event_id === eventId);
  check("the host sees numbers, not names",
    after.status === "past" && after.counts.checked_in === 3 && after.counts.women === null &&
      after.picks.made === 3 && after.picks.mutual === null, after);

  // --------------------------------------------------- codes, money, cancelling
  const made = await rpc(host, "partner_code_create", {});
  check("the host makes a code",
    made.body?.url === `https://mila.example/p/${made.body.code}`, made.body);
  const ledger = (await rpc(host, "partner_ledger_list")).body;
  check("with an empty ledger", ledger.months.length === 0 && ledger.lines.length === 0, ledger);

  const next = (await rpc(host, "partner_event_save", {
    event: { ...form, title: "E2E Evening Walk", starts_at: at(96), ends_at: at(98) },
    submit: true,
  })).body;
  await rpc(reviewer, "admin_event_decide", { event_id: next.event_id, decision: "approve" });
  await take(meera, true, next.event_id);
  await rpc(host, "partner_event_cancel", { event_id: next.event_id, reason: "Heavy rain" });
  const gone = (await rpc(meera, "get_event", { event_id: next.event_id })).body;
  check("a cancelled event says so",
    gone.cancelled === true && gone.my_rsvp.status === "cancelled" && gone.spots_left === 0, gone);
  const cancelled = await until(async () => (await pushed("event_cancelled"))[0], 30);
  check("and the guest is told",
    cancelled?.message.notification.title === "E2E Evening Walk was cancelled", cancelled);
  await sleep(100);
} finally {
  server?.kill();
  const list = (ids) => ids.map((id) => `'${id}'`).join(",") || "null";
  for (const [bucket, path] of paths) {
    await call(`/storage/v1/object/${bucket}/${path}`, {
      method: "DELETE",
      token: env.SECRET_KEY,
      headers: { apikey: env.SECRET_KEY },
    }).catch(() => {});
  }
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
    delete from public.introductions
      where a_id in (${list(members)}) or b_id in (${list(members)});
    delete from public.match_runs where kind = 'event' and params ->> 'event_id' in
      (select id::text from public.events where partner_id in (${list(partners)}));
    delete from public.partner_codes where partner_id in (${list(partners)});
    delete from public.events where partner_id in (${list(partners)});
    delete from public.venues where id = ${venue ? `'${venue}'` : "null"};
    delete from auth.users where id in (${list([...members, ...accounts])});
    delete from public.partners where id in (${list(partners)});`);
  psql(`update public.app_config set value = '${siteBefore}' where key = 'site_url'`);
  psql("alter role mila_engine password null");
}
finish();
