// A date through a real local stack, payments off: the owner adds a café with a
// picture and times, two members say yes, one holds a time, the other confirms
// it, both are told, the clock (pg_cron) lapses an abandoned hold, and twenty
// members at once get one place between them. Takes about two minutes. Run with
// the local stack up: npm run e2e:date
import { createPublicKey, randomUUID } from "node:crypto";
import {
  check,
  client,
  finish,
  functionEnv,
  listen,
  localToken,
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
// A 1x1 JPEG.
const jpeg = Buffer.from(
  "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////" +
    "////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=",
  "base64",
);

const made = [];
const staff = [];
let venue = null;
let uploaded = null;
const crowd = "select id from auth.users where ltrim(phone, '+') like '910077%'";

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

const callSender = () =>
  call("/functions/v1/push-send", { headers: { "x-cron-secret": secrets.CRON_SECRET } });
/** Quiet hours would hold these back if the check ran at night. */
const sendNow = async () => {
  psql("update public.notifications set scheduled_for = now() where sent_at is null");
  await callSender();
};
const pushed = async (kind) =>
  (await received("push")).filter((m) => m.message.data.kind === kind);

try {
  await startFakes();
  await fakes("/sent", "DELETE");
  const account = JSON.parse(Buffer.from(secrets.FCM_SERVICE_ACCOUNT, "base64").toString());
  await fakes("/google/keys", "POST", {
    public_key: createPublicKey(account.private_key).export({ type: "spki", format: "pem" }),
  });
  psql("delete from vault.secrets where name in ('project_url', 'cron_secret')");

  // ------------------------------------------------------------------ the café
  const owner = await staffUser(call, env, "owner");
  const reviewer = await staffUser(call, env, "reviewer");
  staff.push(owner, reviewer);

  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  const saved = await rpc(owner, "admin_venue_save", {
    venue: {
      name: "Filter House",
      address: "12 80 Feet Road",
      city_code: "blr",
      area_id: area,
      lat: 12.9719,
      lng: 77.6412,
      first_date_menu: "Two coffees and a slice",
    },
  });
  check("the owner adds a café", saved.status === 200 && saved.body.is_active, saved.body);
  venue = saved.body.id;
  const badVenue = await rpc(owner, "admin_venue_save", { venue: { name: "No address" } });
  check("an incomplete one is refused with the fields",
    badVenue.body?.message === "invalid_venue" && JSON.parse(badVenue.body.hint).includes("address"),
    badVenue.body);

  uploaded = `${venue}/${randomUUID()}.jpg`;
  const upload = (who) =>
    call(`/storage/v1/object/venue-assets/${uploaded}`, {
      token: who.token,
      raw: jpeg,
      headers: { "content-type": "image/jpeg" },
    });
  check("a reviewer can't upload café pictures", (await upload(reviewer)).status >= 400);
  const stored = await upload(owner);
  check("the owner can", stored.status === 200, stored.body);
  await rpc(owner, "admin_venue_save", { venue: { id: venue, photo_path: uploaded } });

  const tomorrow = psql("select (now() at time zone 'Asia/Kolkata')::date + 1");
  const bulk = await rpc(owner, "admin_venue_slots_bulk", {
    venue_id: venue,
    weekdays: [1, 2, 3, 4, 5, 6, 7],
    times: ["11:00", "19:00"],
    from_date: tomorrow,
    weeks: 1,
    capacity: 1,
  });
  check("and a week of times", bulk.body?.created === 14, bulk.body);
  const slots = await rpc(owner, "admin_venue_slots", { venue_id: venue, from: tomorrow });
  check("which are listed", slots.body?.length === 14, slots.body);

  // --------------------------------------------------------------- mutual yes
  const asha = await member("Asha", "woman");
  const ravi = await member("Ravi", "man");
  const intro = (await rpc(reviewer, "admin_create_intro", {
    a_id: asha.id,
    b_id: ravi.id,
    note_for_a: "You both like long walks.",
    note_for_b: "You both cook on Sundays.",
  })).body.intro_id;
  await rpc(ravi, "respond_to_intro", { intro_id: intro, kind: "yes" });
  const mutual = (await rpc(asha, "respond_to_intro", { intro_id: intro, kind: "yes" })).body;
  check("both say yes", mutual?.status === "mutual" && mutual.date_id, mutual);
  const dateId = mutual.date_id;

  const options = (await rpc(asha, "get_date_options", { date_id: dateId })).body;
  check("two times are offered",
    options?.date.step === "choose_slot" && options.options.length === 2 &&
      options.options.every((o) => o.available), options);
  const [first, second] = options.options;
  check("with the café and the journey",
    first.venue.name === "Filter House" && first.venue.area === "Indiranagar" &&
      first.venue.lat === 12.9719 && first.my_travel_minutes === 10, first);
  const picture = await fetch(first.venue.photo_url);
  check("the picture's address is public and works",
    picture.status === 200 && picture.headers.get("content-type") === "image/jpeg",
    { url: first.venue.photo_url, status: picture.status });

  // ------------------------------------------- an abandoned hold, by the clock
  const held = await rpc(asha, "book_date", { date_id: dateId, slot_id: second.slot_id });
  check("she holds a time", held.body?.date.step === "wait_for_other", held.body);
  psql(`update public.dates set held_until = now() - interval '1 second' where id = '${dateId}'`);
  const released = () =>
    psql(`select slot_id is null from public.dates where id = '${dateId}'`) === "t";
  const lapsed = await until(released, 90, 2000);
  check("the clock lapses it within a minute", lapsed,
    psql(`select status, return_message from cron.job_run_details
          order by start_time desc limit 3`));
  const booked = psql(`select booked from public.venue_slots where id = '${second.slot_id}'`);
  check("and the place is free again", booked === "0", booked);
  check("she is back to choosing",
    (await rpc(asha, "get_date", { date_id: dateId })).body.step === "choose_slot");

  // ------------------------------------------------------- hold, then confirm
  const socket = await listen(env, ravi.token);
  check("he listens on his own channel", socket.ready, socket.problem);
  const now = (await rpc(asha, "get_date_options", { date_id: dateId })).body.options;
  const slot = now.find((o) => o.available).slot_id;
  const picked = await rpc(asha, "book_date", { date_id: dateId, slot_id: slot });
  check("she picks a time",
    picked.body?.date.step === "wait_for_other" && picked.body.needs_payment === false,
    picked.body);
  check("his screen is nudged",
    await until(() => socket.events.some((e) => e.event === "dates"), 15), socket.events);
  check("with nothing of the date in it",
    socket.events.filter((e) => e.event === "dates")
      .every((e) => Object.keys(e.row).join() === "id" && e.row.id !== dateId),
    socket.events.at(-1));
  await socket.close();

  const his = (await rpc(ravi, "get_date", { date_id: dateId })).body;
  check("he is asked to confirm",
    his.step === "confirm_slot" && his.held_by_me === false && his.held_until &&
      his.payer === "nobody", his);
  await sendNow();
  const holdPush = (await until(async () => {
    const sent = await pushed("slot_held");
    return sent.length && sent;
  }, 30))?.at(-1);
  check("with a push that opens the booking",
    holdPush?.message.data.route === `/dates/book/${intro}` &&
      holdPush.message.notification.title === "Asha picked a time", holdPush);

  const confirmed = await rpc(ravi, "book_date", { date_id: dateId, slot_id: slot });
  check("he confirms: booked, nothing to pay",
    confirmed.body?.date.status === "booked" && confirmed.body.needs_payment === false,
    confirmed.body);
  check("one place is taken",
    psql(`select booked from public.venue_slots where id = '${slot}'`) === "1");
  const mine = (await rpc(asha, "get_dates")).body;
  check("it is in her upcoming dates",
    mine.upcoming.length === 1 && mine.upcoming[0].slot.slot_id === slot &&
      mine.upcoming[0].cancel_policy.can_cancel, mine);
  await sendNow();
  const bookedPush = (await until(async () => {
    const sent = await pushed("date_booked");
    return sent.length && sent;
  }, 30))?.at(-1);
  check("and she is told it is on",
    bookedPush?.message.data.route === `/dates/${dateId}` &&
      bookedPush.message.notification.title === "You're meeting Ravi", bookedPush);

  const outsider = await member("Omar", "man");
  const peek = await rpc(outsider, "get_date", { date_id: dateId });
  check("someone else finds nothing", peek.body?.message === "not_found", peek.body);
  const rows = await call(`/rest/v1/dates?select=id&id=eq.${dateId}`, {
    method: "GET",
    token: outsider.token,
  });
  check("not even the row", rows.status === 200 && rows.body.length === 0, rows.body);
  const machine = await rpc(outsider, "confirm_booking", { p_date_id: dateId });
  check("and can't call the machinery", machine.status >= 400, machine.body);

  // ------------------------------------------ twenty at once for one place
  const free = psql(`select id from public.venue_slots where venue_id = '${venue}'
    and booked = 0 and starts_at > now() + interval '2 days' order by starts_at limit 1`);
  psql(`insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
        select gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated',
               'authenticated', '910077' || lpad(n::text, 6, '0'), now()
        from generate_series(1, 40) as n;`);
  const ids = psql(`select id from auth.users where ltrim(phone, '+') like '910077%'
    order by phone`).split("\n");
  made.push(...ids);
  ids.forEach((id, i) => setUpMember(id, `Crowd${i}`, i % 2 ? "man" : "woman"));
  // +9100... is a test number, so these meet in a test café.
  const testVenue = psql(`
    insert into public.venues (name, city_code, area_id, address, is_test)
    values ('Crowd Cafe', 'blr', '${area}', '1 Test Road', true) returning id`).split("\n")[0];
  const oneSlot = psql(`insert into public.venue_slots (venue_id, starts_at, capacity)
    select '${testVenue}', starts_at, 1 from public.venue_slots where id = '${free}'
    returning id`).split("\n")[0];
  const pairs = [];
  for (let i = 0; i < 40; i += 2) {
    const row = psql(`
      insert into public.introductions (city_code, a_id, b_id, status, note_for_a, note_for_b,
        sent_at, expires_at, mutual_at)
      values ('blr', least('${ids[i]}'::uuid, '${ids[i + 1]}'),
        greatest('${ids[i]}'::uuid, '${ids[i + 1]}'), 'mutual', 'a', 'b', now(),
        now() + interval '48 hours', now()) returning id`).split("\n")[0];
    const date = psql(`select public.create_date('${row}')`);
    psql(`update public.dates set offered_slot_ids = array['${oneSlot}']::uuid[]
          where id = '${date}'`);
    pairs.push({ date, token: localToken(env, ids[i]) });
  }
  const race = await Promise.all(
    pairs.map((p) => rpc(p, "book_date", { date_id: p.date, slot_id: oneSlot })),
  );
  const won = race.filter((r) => r.status === 200);
  const refused = race.filter((r) => r.body?.message === "slot_taken");
  check("exactly one of twenty gets the place", won.length === 1 && refused.length === 19,
    race.map((r) => r.body?.message ?? r.status));
  check("and it is counted once",
    psql(`select booked || ',' || (select count(*) from public.dates where slot_id = '${oneSlot}')
          from public.venue_slots where id = '${oneSlot}'`) === "1,1");

  // -------------------------------------------------------------- the café cancels
  const moved = await rpc(owner, "admin_slot_cancel", { slot_id: slot, reason: "Private booking" });
  check("the owner cancels a booked time", moved.body?.dates_moved === 1, moved.body);
  const after = (await rpc(ravi, "get_date", { date_id: dateId })).body;
  check("they choose again",
    after.status === "pending_slot" && after.step === "choose_slot" && after.slot === null, after);
  await sendNow();
  await sleep(1000);
  check("both are told the date changed", (await pushed("date_changed")).length === 2,
    await pushed("date_changed"));

  // ------------------------------------------------------------------ cancel
  const options2 = (await rpc(ravi, "get_date_options", { date_id: dateId })).body.options;
  await rpc(ravi, "book_date", { date_id: dateId, slot_id: options2[0].slot_id });
  await rpc(asha, "book_date", { date_id: dateId, slot_id: options2[0].slot_id });
  const stale = await rpc(asha, "cancel_date", { date_id: dateId, expected_refund: "full" });
  check("a cancel says what it expects back", stale.body?.message === "refund_changed", stale.body);
  const cancelled = await rpc(asha, "cancel_date", {
    date_id: dateId,
    reason: "Travelling",
    expected_refund: "not_applicable",
  });
  check("she cancels",
    cancelled.body?.date.status === "cancelled" && cancelled.body.date.cancelled_by === "me" &&
      cancelled.body.refund === "not_applicable", cancelled.body);
  const theirs = (await rpc(ravi, "get_dates")).body;
  check("it is in his past dates, cancelled by her",
    theirs.past.length === 1 && theirs.past[0].cancelled_by === "other", theirs);
} finally {
  const ids = made.map((id) => `'${id}'`).join(",") || "null";
  const staffIds = staff.map((s) => `'${s.id}'`).join(",") || "null";
  psql(`set storage.allow_delete_query = 'true';
        delete from storage.objects where bucket_id = 'venue-assets' and name = '${uploaded}';
        delete from public.introductions where a_id in (${ids}) or b_id in (${ids})
          or a_id in (${crowd}) or b_id in (${crowd});
        delete from public.venues where id = ${venue ? `'${venue}'` : "null"}
          or name = 'Crowd Cafe';
        delete from auth.users where id in (${ids}) or id in (${staffIds});`);
}
finish();
