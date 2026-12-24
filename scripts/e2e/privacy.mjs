// Privacy through a real local stack: a copy of a member's data built by the
// database's own schedule and downloaded, a message to support answered by
// email, then deletion with a date booked, restore, deletion again and the
// nightly erasure of files and rows. Takes about two minutes. Run with the
// local stack up: npm run e2e:privacy
import { randomUUID } from "node:crypto";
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
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
const fn = (user, name, body = {}) => call(`/functions/v1/${name}`, { token: user.token, body });
const cron = (name) =>
  call(`/functions/v1/${name}`, { headers: { "x-cron-secret": secrets.CRON_SECRET } });

const made = [];
const staff = [];
let venue = null;

async function member(name, gender) {
  const user = await signInByPhone(call);
  made.push(user.id);
  setUpMember(user.id, name, gender);
  const picture = `${user.id}/checked/${randomUUID()}.jpg`;
  await call(`/storage/v1/object/photos/${picture}`, {
    token: env.SECRET_KEY,
    raw: photo,
    headers: { apikey: env.SECRET_KEY, "content-type": "image/jpeg" },
  });
  psql(`insert into public.photos (user_id, id, storage_path, position, moderation, width, height)
        values ('${user.id}', gen_random_uuid(), '${picture}', 0, 'approved', 16, 20)`);
  return { ...user, name, picture };
}

/** Signs the same number in again; the old session is left as it was. */
async function signInAgain(user) {
  psql("delete from public.sms_sends");
  await call("/auth/v1/otp", { body: { phone: user.phone } });
  const verified = await call("/auth/v1/verify", {
    body: { type: "sms", phone: user.phone, token: await smsCode(user.phone) },
  });
  if (!verified.body?.access_token) throw new Error(JSON.stringify(verified.body));
  return { token: verified.body.access_token, id: verified.body.user.id };
}

function bookedDate(one, two) {
  const slot = psql(`insert into public.venue_slots (venue_id, starts_at, capacity)
    values ('${venue}', date_trunc('hour', now()) + interval '5 days', 5)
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
  return { date, conversation };
}

const objects = (bucket, folder) =>
  Number(psql(`select count(*) from storage.objects
    where bucket_id = '${bucket}' and name like '${folder}/%'`));

try {
  await startFakes();
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);
  venue = psql(`insert into public.venues (name, city_code, area_id, address)
    select 'Banyan Cafe', 'blr', id, '2 Church Street' from public.areas
    where city_code = 'blr' and name = 'Indiranagar' returning id`).split("\n")[0];
  const support = await staffUser(call, env, "support");
  staff.push(support);
  const asha = await member("Asha", "woman");
  const ravi = await member("Ravikiran", "man");
  const booked = bookedDate(asha, ravi);
  psql(`update public.private_details set email = 'asha-${asha.digits}@e2e.test'
        where user_id = '${asha.id}'`);
  await rpc(asha, "send_message",
    { id: randomUUID(), conversation_id: booked.conversation, body: "See you at the Banyan" });
  await rpc(ravi, "send_message",
    { id: randomUUID(), conversation_id: booked.conversation, body: "Ravikiran will be early" });
  psql(`insert into public.payments (user_id, date_id, purpose, amount_paise, status,
          idempotency_key, razorpay_payment_id, invoice_number, raw)
        values ('${asha.id}', '${booked.date}', 'date_pass', 39900, 'captured',
          gen_random_uuid()::text, 'pay_${asha.digits}', 'E2E-${asha.digits}',
          '{"id": "pay_x", "contact": "${asha.phone}", "amount": 39900}')`);

  // ----------------------------------------------------------- a copy of her data
  const asked = await fn(asha, "export-my-data");
  check("she asks for her data", asked.status === 200 && asked.body.status === "pending",
    asked.body);
  const again = await fn(asha, "export-my-data");
  check("asking again while it is made is refused",
    again.status === 409 && again.body.error.code === "request_pending", again.body);
  // pg_cron runs export-build every minute, signed with the vault secret.
  const done = await until(async () => {
    const got = await rpc(asha, "get_export", {});
    return got.body?.status === "done" ? got.body : null;
  }, 90, 2000);
  check("the schedule builds it within a minute", done?.expires_at,
    psql("select status, error from public.data_requests order by requested_at desc limit 1"));
  const link = await fn(asha, "export-download", { request_id: asked.body.request_id });
  check("she gets a link on the public address",
    link.status === 200 && link.body.url.startsWith(env.API_URL), link.body);
  const file = await fetch(link.body.url);
  const text = await file.text();
  // A page to read, with the same data inside it.
  const inside = text.match(/<script type="application\/json" id="data">(.*?)<\/script>/s);
  const copy = JSON.parse(inside?.[1] ?? "{}");
  check("she gets a page she can read",
    text.startsWith("<!doctype html>") && text.includes("<h2>Your profile</h2>"),
    text.slice(0, 200));
  check("the file holds her profile, message and date",
    file.status === 200 && copy.account.phone === asha.phone &&
      copy.profile.first_name === "Asha" && text.includes("See you at the Banyan") &&
      copy.dates[0]?.venue === "Banyan Cafe", { status: file.status, keys: Object.keys(copy) });
  check("and nothing of his", !text.includes("Ravikiran") && !text.includes(ravi.id) &&
    !text.includes(ravi.digits), text.match(/.{40}Ravi.{40}/)?.[0]);
  check("her photo is in it, with no link to run out",
    text.includes('src="data:image/') && !("storage_path" in copy.photos[0]), copy.photos);
  const theirs = await fn(ravi, "export-download", { request_id: asked.body.request_id });
  check("he cannot download it", theirs.status === 404, theirs.body);

  // ------------------------------------------------------------ consent choices
  const off = await rpc(asha, "set_consent", { purpose: "analytics", granted: false });
  const consents = await rpc(asha, "get_consents", {});
  check("she withdraws analytics",
    off.status < 300 &&
      consents.body.find((c) => c.purpose === "analytics")?.granted === false, consents.body);

  // -------------------------------------------------------------------- support
  const written = await rpc(asha, "contact_support",
    { topic: "payment", message: "Was I charged twice for this date?" });
  check("she writes to support and gets a reference",
    /^ML-[A-Z0-9]{6}$/.test(written.body?.reference ?? ""), written.body);
  const inbox = await rpc(support, "admin_support_queue", {});
  const mine = inbox.body?.find((r) => r.reference === written.body.reference);
  check("support sees it with her number", mine?.member.phone_e164 === asha.phone, inbox.body);
  const replied = await rpc(support, "admin_support_reply",
    { request_id: mine.request_id, text: "Only once. The receipt is in your inbox.", close: true });
  check("and answers it", replied.status < 300, replied.body);
  psql(`update public.notifications set scheduled_for = now()
        where user_id = '${asha.id}' and sent_at is null`);
  const notices = await rpc(asha, "get_notifications", {});
  check("she reads the answer in the app",
    notices.body.some((n) => n.body === "Only once. The receipt is in your inbox."), notices.body);
  await cron("email-send");
  const mail = await until(async () =>
    (await received("email")).find((m) =>
      m.text?.includes("Only once. The receipt is in your inbox.")), 90, 2000);
  check("and by email", mail, await received("email"));

  // --------------------------------------------------------------------- delete
  const unconfirmed = await fn(asha, "delete-my-account", {});
  check("deleting needs the word typed", unconfirmed.status === 400, unconfirmed.body);
  const soon = await fn(asha, "delete-my-account", { confirm: "DELETE" });
  check("a booked date is mentioned first",
    soon.status === 409 && soon.body.error.code === "active_date_soon", soon.body);
  const deleted = await fn(asha, "delete-my-account",
    { confirm: "DELETE", even_with_date: true });
  check("then the account closes, to be erased in 30 days",
    deleted.status === 200 && /^\d{4}-\d{2}-\d{2}$/.test(deleted.body.hard_delete_on),
    deleted.body);
  const refreshed = await call("/auth/v1/token?grant_type=refresh_token",
    { body: { refresh_token: asha.refreshToken } });
  check("her sessions are over", refreshed.status === 400 || refreshed.status === 401,
    refreshed);
  const late = await rpc(asha, "get_export", {});
  check("the old token opens nothing", late.body?.message === "account_closed", late.body);
  check("the date is cancelled",
    psql(`select status from public.dates where id = '${booked.date}'`) === "cancelled",
    booked.date);

  // -------------------------------------------------------------------- restore
  const back = await signInAgain(asha);
  const route = await rpc(back, "get_onboarding", {});
  check("signing in again offers to bring it back",
    route.body?.next_route === "/restore" &&
      route.body.hard_delete_on === deleted.body.hard_delete_on, route.body);
  const restored = await rpc(back, "restore_my_account", {});
  check("and it comes back", restored.body?.state === "active", restored.body);

  // -------------------------------------------------------------------- erasure
  const twice = await fn(back, "delete-my-account", { confirm: "DELETE" });
  check("she deletes again", twice.status === 200, twice.body);
  // Thirty days can't be waited for.
  psql(`update public.profiles set erase_after = now() - interval '1 minute'
        where id = '${asha.id}'`);
  check("her files are there before",
    objects("photos", asha.id) === 1 && objects("exports", asha.id) === 1,
    [objects("photos", asha.id), objects("exports", asha.id)]);
  psql("select public.invoke_edge_function('hard-delete')");
  const gone = await until(
    () => psql(`select count(*) from auth.users where id = '${asha.id}'`) === "0", 60, 1000);
  check("the nightly run erases her", gone,
    psql("select status_code, content from net._http_response order by id desc limit 3"));
  check("with her files",
    objects("photos", asha.id) === 0 && objects("exports", asha.id) === 0,
    [objects("photos", asha.id), objects("exports", asha.id)]);
  check("his are untouched", objects("photos", ravi.id) === 1, objects("photos", ravi.id));
  check("the payment stays without her or her number",
    psql(`select (user_id is null) || ' ' || (raw::text not like '%${asha.digits}%')
          from public.payments where invoice_number = 'E2E-${asha.digits}'`) === "true true",
    psql(`select user_id, raw from public.payments where invoice_number = 'E2E-${asha.digits}'`));
  const fresh = await signInAgain(asha);
  check("the number then makes a new account", fresh.id !== asha.id, fresh.id);
  made.push(fresh.id);

  // ------------------------------------- someone else's copy is the owner's alone
  const owner = await staffUser(call, env, "owner");
  staff.push(owner);
  const meera = await member("Meera", "woman");
  const reason = { user_id: meera.id, reason: "Asked by phone." };
  const closed = await rpc(support, "admin_delete_member", reason);
  const wanted = await rpc(support, "admin_request_export", reason);
  check("support can close an account and ask for its copy",
    closed.status === 200 && wanted.status === 200, [closed.body, wanted.body]);
  await cron("export-build");
  const path = await until(() => psql(`select file_path from public.data_requests
    where id = '${wanted.body.request_id}' and status = 'done'`), 60, 1000);
  const request = { request_id: wanted.body.request_id };
  const refused = await rpc(support, "admin_export_file", request);
  check("but not read it", refused.body?.message === "not_allowed", refused.body);
  const stored = (who) => fetch(`${env.API_URL}/storage/v1/object/authenticated/exports/${path}`,
    { headers: { apikey: env.PUBLISHABLE_KEY, authorization: `Bearer ${who.token}` } });
  const direct = await stored(support);
  check("nor from storage", path && direct.status >= 400, [path, direct.status]);
  const signed = await call(`/storage/v1/object/sign/exports/${path}`,
    { token: support.token, body: { expiresIn: 60 } });
  check("nor through a signed link", signed.status >= 400, signed);
  const listed = await call("/storage/v1/object/list/exports",
    { token: support.token, body: { prefix: meera.id } });
  check("nor see it listed", listed.body?.length === 0, listed.body);
  const allowed = await rpc(owner, "admin_export_file", request);
  const fetched = await stored(owner);
  check("the owner downloads it",
    allowed.body === path && fetched.status === 200 &&
      (await fetched.text()).includes(meera.phone), [allowed.body, fetched.status]);

  // ------------------------------------------------------------- expired copies
  const his = await fn(ravi, "export-my-data");
  await cron("export-build");
  await until(() => objects("exports", ravi.id) === 1, 60, 1000);
  psql(`update public.data_requests set completed_at = now() - interval '8 days'
        where id = '${his.body.request_id}'`);
  const purged = await cron("purge-files");
  check("a copy is removed after seven days",
    purged.body?.exports_deleted >= 1 && objects("exports", ravi.id) === 0, purged.body);
  const expired = await fn(ravi, "export-download", { request_id: his.body.request_id });
  check("and can't be downloaded", expired.status === 409, expired.body);
} finally {
  const test = `(invoice_number like 'E2E-%' or user_id in (${
    made.map((id) => `'${id}'`).join(",") || "null"}))`;
  psql(`delete from public.refunds where payment_id in (select id from public.payments where ${test});
        delete from public.payments where ${test};`);
  for (const id of made) psql(`delete from auth.users where id = '${id}'`);
  psql("delete from public.support_requests where user_id is null");
  for (const user of staff) psql(`delete from auth.users where id = '${user.id}'`);
  if (venue) {
    psql(`delete from public.venue_slots where venue_id = '${venue}';
          delete from public.venues where id = '${venue}';`);
  }
  psql("delete from vault.secrets where name in ('project_url', 'cron_secret')");
}

finish();
