// Running the service through a real local stack: settings and health, inviting
// a partner, a live event changed with approval, emailed to its host, its old
// picture purged, a guest checked in by name, staff cancelling it, and an
// identity check whose outcome reaches the member by text. Takes about two
// minutes. Run with the local stack up: npm run e2e:ops
import { randomInt, randomUUID } from "node:crypto";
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
  stackEnv,
  staffUser,
  startFakes,
  until,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const FAKES = `http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}`;
const rpc = (user, name, body = {}) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
const fn = (user, name, body = {}) => call(`/functions/v1/${name}`, { token: user.token, body });
const cron = (name) =>
  call(`/functions/v1/${name}`, { headers: { "x-cron-secret": secrets.CRON_SECRET } });
const service = (name, body) =>
  call(`/rest/v1/rpc/${name}`,
    { token: env.SECRET_KEY, headers: { apikey: env.SECRET_KEY }, body });

const run = randomInt(1e8);
const address = (name) => `${name}-${run}@e2e.test`;
const made = [];
const partners = [];
let venue = null;
const before = {
  site: psql("select value::text from public.app_config where key = 'site_url'"),
  note: psql("select value::text from public.app_config where key = 'note_max_chars'"),
  template: psql(`select coalesce(dlt_template_id, '') from public.notification_templates
                  where kind = 'verified' and channel = 'sms'`),
};

/** The first email to `to` with this subject. */
const mailTo = (to, subject) =>
  until(async () => {
    await cron("email-send");
    return (await received("email")).find((m) => m.to.includes(to) && m.subject === subject);
  }, 40, 2000);

async function picture(host, event) {
  const path = `${event}/${randomUUID()}.jpg`;
  const stored = await call(`/storage/v1/object/event-assets/${path}`,
    { token: host.token, raw: photo, headers: { "content-type": "image/jpeg" } });
  if (stored.status !== 200) throw new Error(`upload: ${JSON.stringify(stored.body)}`);
  return path;
}

const stored = (path) =>
  psql(`select count(*) from storage.objects
        where bucket_id = 'event-assets' and name = '${path}'`) === "1";

/** Follows the sign-in link in a mail. */
async function signInByLink(mail) {
  const token = new URL(mail.text.match(/https?:\/\/\S+\/auth\/confirm\?\S+/)[0])
    .searchParams.get("token_hash");
  const verified = await call("/auth/v1/verify",
    { body: { type: "magiclink", token_hash: token } });
  if (!verified.body?.access_token) throw new Error(JSON.stringify(verified.body));
  return { token: verified.body.access_token, id: verified.body.user.id };
}

try {
  await startFakes();
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');
        update public.app_config set value = '"http://localhost:3000"' where key = 'site_url';`);
  const owner = await staffUser(call, env, "owner");
  made.push(owner.id);
  const safety = await staffUser(call, env, "safety");
  made.push(safety.id);

  // -------------------------------------------------------- settings and health
  const config = await rpc(owner, "admin_config");
  check("the owner reads the settings",
    config.body?.config.some((c) => c.key === "note_max_chars" && c.description), config);
  const set = await rpc(owner, "admin_config_set", { key: "note_max_chars", value: 120 });
  const seen = await call("/rest/v1/rpc/get_public_config", {});
  check("a change shows to apps at once",
    set.status === 200 && seen.body.note_max_chars === 120, [set.body, seen.body]);
  const outsider = await rpc(safety, "admin_config_set", { key: "note_max_chars", value: 90 });
  check("only the owner changes them", outsider.body?.message === "not_allowed", outsider.body);
  const metrics = await rpc(safety, "admin_metrics");
  check("any staff reads the launch numbers",
    metrics.body?.tiles.some((t) => t.key === "women_share"), metrics.body);
  const beat = await service("report_host_health",
    { disk_used_percent: 91, last_backup_at: new Date().toISOString() });
  psql("select public.health_watch()");
  const home = await rpc(owner, "admin_home");
  check("a nearly full disk becomes an alert",
    beat.status < 300 && home.body?.alerts.some((a) => a.kind === "disk_full"),
    [beat.body, home.body?.alerts]);

  // ------------------------------------------------------------------- partners
  for (const name of ["Run Club", "Mixers"]) {
    const saved = await rpc(owner, "admin_partner_save", {
      partner: {
        name: `E2E ${name} ${run}`,
        kind: "run_club",
        city_code: "blr",
        contact_email: address(name.split(" ")[0].toLowerCase()),
      },
    });
    partners.push(saved.body.id);
    await rpc(owner, "admin_partner_vet", {
      partner_id: saved.body.id,
      checklist: {
        video_call: true,
        two_references: true,
        venue_permission: true,
        code_of_conduct: true,
      },
    });
  }
  const hostMail = address("host");
  const invite = { email: hostMail, kind: "partner", partner_id: partners[0] };
  const invited = await fn(owner, "admin-invite-user", invite);
  const subject = `Your sign-in link for E2E Run Club ${run} on Mila`;
  const first = await mailTo(hostMail, subject);
  check("a partner is invited by mail", invited.body?.invited === true && first, invited);
  const host = await signInByLink(first);
  made.push(host.id);
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  const moved = await fn(owner, "admin-invite-user", { ...invite, partner_id: partners[1] });
  check("their address is not moved to another partner",
    moved.body?.error?.code === "other_partner" && (await received("email")).length === 0,
    moved);
  const repeat = await fn(owner, "admin-invite-user", invite);
  check("inviting a signed-in user again is refused",
    repeat.body?.error?.code === "already_member", repeat);
  const resent = await fn(owner, "admin-invite-user", { ...invite, resend: true });
  const second = await mailTo(hostMail, subject);
  check("but a new link can be sent", resent.body?.invited === true && second, resent);
  check("and it signs them in", (await signInByLink(second)).id === host.id);

  // ----------------------------------------------------------------- the event
  venue = psql(`insert into public.venues (name, city_code, area_id, address)
    select 'Ops Cafe ${run}', 'blr', id, '3 Church Street' from public.areas
    where city_code = 'blr' and name = 'Indiranagar' returning id`).split("\n")[0];
  const day = 86_400_000;
  const draft = await rpc(host, "partner_event_save", {
    event: {
      title: "Morning run",
      description: "Five easy kilometres.",
      starts_at: new Date(Date.now() + 10 * day).toISOString(),
      ends_at: new Date(Date.now() + 10 * day + 7_200_000).toISOString(),
      venue_id: venue,
      capacity: 6,
      price_paise: 0,
    },
  });
  const event = draft.body?.event_id;
  if (!event) throw new Error(JSON.stringify(draft.body));
  const oldPicture = await picture(host, event);
  await rpc(host, "partner_event_save",
    { event: { event_id: event, image_path: oldPicture }, submit: true });
  await rpc(owner, "admin_event_decide", { event_id: event, decision: "approve" });
  check("the host is emailed the approval",
    await mailTo(hostMail, "Your event is approved"), await received("email"));

  const guest = await signInByPhone(call);
  made.push(guest.id);
  setUpMember(guest.id, "Meera", "woman");
  const going = await rpc(guest, "rsvp_event", { event_id: event, going: true });
  check("a member takes a place", going.body?.my_rsvp?.status === "going", going.body);

  const newPicture = await picture(host, event);
  const changed = await rpc(host, "partner_event_save", {
    event: { event_id: event, title: "Sunrise run", image_path: newPicture },
    submit: true,
  });
  check("the host changes a live event",
    changed.body?.change?.status === "waiting_approval" && changed.body.title === "Morning run",
    changed.body);
  const queue = await rpc(owner, "admin_events_queue");
  const waiting = queue.body?.find((e) => e.event_id === event);
  check("staff see what would change",
    waiting?.change_of_live === true && waiting.changed.join() === "image_path,title", waiting);
  const still = await rpc(guest, "get_event", { event_id: event });
  check("members still see what was approved", still.body?.title === "Morning run", still.body);
  await rpc(owner, "admin_event_decide", { event_id: event, decision: "approve" });
  const now = await rpc(guest, "get_event", { event_id: event });
  check("then the new one", now.body?.title === "Sunrise run", now.body);
  check("and the host hears", await mailTo(hostMail, "Your changes are live"));

  psql(`update storage.objects set created_at = now() - interval '2 days'
        where bucket_id = 'event-assets' and name like '${event}/%'`);
  const purged = await cron("purge-files");
  check("the replaced picture is removed, the new one kept",
    purged.body?.event_assets_deleted >= 1 && !stored(oldPicture) && stored(newPicture),
    purged.body);

  // ------------------------------------------------------------------ the door
  psql(`update public.events set starts_at = now() + interval '1 hour',
          ends_at = now() + interval '3 hours' where id = '${event}'`);
  const list = await rpc(host, "partner_guest_list", { event_id: event });
  const arrived = await rpc(host, "partner_check_in_guest",
    { event_id: event, guest_ref: list.body?.[0]?.guest_ref });
  check("a guest without their phone is checked in by name",
    arrived.body?.first_name === "Meera" && arrived.body.already === false, arrived.body);

  // --------------------------------------------------------------- staff cancel
  const events = await rpc(safety, "admin_events");
  check("staff find the live event",
    events.body?.some((e) => e.event_id === event && e.going === 1), events.body);
  const cancelled = await rpc(safety, "admin_event_cancel",
    { event_id: event, reason: "The venue is closed today." });
  const gone = await rpc(guest, "get_event", { event_id: event });
  check("and cancel it", cancelled.status < 300 && gone.body?.cancelled === true, gone.body);
  const why = await mailTo(hostMail, "Your event was cancelled");
  check("with the reason in the host's mail",
    why?.text.includes("The venue is closed today."), why);

  // ----------------------------------------------------------- an identity check
  psql(`update public.notification_templates set dlt_template_id = 'local-verified'
        where kind = 'verified' and channel = 'sms'`);
  const applicant = await signInByPhone(call);
  made.push(applicant.id);
  const verification = psql(`insert into public.verifications
      (user_id, provider, provider_ref, status, step, selfie_at)
    values ('${applicant.id}', 'manual', '${randomUUID()}', 'pending', 'call', now())
    returning id`).split("\n")[0];
  const waitingCalls = await rpc(safety, "admin_verification_queue");
  check("the queue says when to call",
    waitingCalls.body?.some((v) => v.verification_id === verification && v.call_window),
    waitingCalls.body);
  const missed = await rpc(safety, "admin_verification_missed",
    { verification_id: verification, note: "No answer" });
  check("an unanswered call is recorded", missed.body?.missed_calls === 1, missed.body);
  await fetch(`${FAKES}/sent`, { method: "DELETE" });
  const passed = await rpc(safety, "admin_verify_member", {
    verification_id: verification,
    decision: "pass",
    dob: "1996-02-03",
    legal_name: "Test Applicant",
    doc_kind: "passport",
    doc_last4: "1234",
    face_matches: true,
  });
  // It may be night in India, when this would otherwise wait for the morning.
  psql(`update public.notifications set scheduled_for = now()
        where user_id = '${applicant.id}' and sent_at is null`);
  const text = await until(async () => {
    await cron("push-send");
    return (await received("sms")).find((m) =>
      m.to === applicant.phone && m.templateId === "local-verified");
  }, 40, 2000);
  check("with no push to reach them, the outcome goes by text",
    passed.body?.status === "passed" && text, [passed.body, await received("sms")]);
} finally {
  const ids = (list) => list.map((id) => `'${id}'`).join(",") || "null";
  psql(`delete from public.notifications
          where user_id is null and payload ->> 'to_email' like '%-${run}@e2e.test';
        delete from public.event_rsvps
          where event_id in (select id from public.events where partner_id in (${ids(partners)}));
        delete from public.events where partner_id in (${ids(partners)});
        delete from public.partner_users where partner_id in (${ids(partners)});
        delete from public.partner_codes where partner_id in (${ids(partners)});
        delete from public.partners where id in (${ids(partners)});
        delete from public.invited_emails where email like '%-${run}@e2e.test';
        delete from public.host_health;
        delete from public.ops_alerts where dedupe_key like 'health:%';`);
  for (const id of made) psql(`delete from auth.users where id = '${id}'`);
  if (venue) psql(`delete from public.venues where id = '${venue}'`);
  psql(`update public.app_config set value = '${before.site}' where key = 'site_url';
        update public.app_config set value = '${before.note}' where key = 'note_max_chars';
        update public.notification_templates set dlt_template_id = nullif('${before.template}', '')
          where kind = 'verified' and channel = 'sms';
        delete from vault.secrets where name in ('project_url', 'cron_secret');`);
}

finish();
