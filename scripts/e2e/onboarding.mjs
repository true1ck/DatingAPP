// Onboarding from phone sign-in to an approved profile, through the real Edge
// Functions, storage and database, plus the under-21 refusal. Uses the sandbox
// verification provider. Run with the local stack up: npm run e2e:onboarding
import { createHmac, randomUUID } from "node:crypto";
import { check, client, finish, functionEnv, psql, signInByPhone, sleep, stackEnv } from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
// A 16x20 JPEG whose EXIF block carries a camera name and GPS position.
const photo = Buffer.from(
  "/9j/4AAQSkZJRgABAQAAAQABAAD/4QBuRXhpZgAATU0AKgAAAAgAAgEPAAIAAAAKAAAAJoglAAQAAAABAAAAMAAAAABFMkVDQU1FUkEAAAIAAQACAAAAAk4AAAAAAgAFAAAAAwAAAE4AAAAAAAAADAAAAAEAAAA6AAAAAQAAABEAAAAB/9sAQwANCQoLCggNCwoLDg4NDxMgFRMSEhMnHB4XIC4pMTAuKS0sMzpKPjM2RjcsLUBXQUZMTlJTUjI+WmFaUGBKUVJP/9sAQwEODg4TERMmFRUmTzUtNU9PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09P/8AAEQgAFAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/aAAwDAQACEQMRAD8Ay6KKK5DqCiiigD//2Q==",
  "base64",
);

const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
const invoke = (user, name, body) => call(`/functions/v1/${name}`, { token: user.token, body });
const yearsAgo = (years) => {
  const date = new Date();
  date.setFullYear(date.getFullYear() - years);
  return date.toISOString().slice(0, 10);
};

function webhook(payload, secret = secrets.SANDBOX_WEBHOOK_SECRET) {
  const body = JSON.stringify(payload);
  const at = String(Math.floor(Date.now() / 1000));
  return call("/functions/v1/verification-webhook", {
    raw: body,
    headers: {
      "content-type": "application/json",
      "x-sandbox-timestamp": at,
      "x-sandbox-signature": createHmac("sha256", secret).update(`${at}.${body}`).digest("hex"),
    },
  });
}

async function admitted() {
  const user = await signInByPhone(call);
  await rpc(user, "accept_consents", { notice_version: "v1", purposes: ["core_service"] });
  await rpc(user, "join_waitlist", { city_code: "blr", gender: "woman" });
  return user;
}

const passResult = (ref, dob) => ({
  ref,
  status: "passed",
  liveness_passed: true,
  face_match_score: 0.98,
  name_match: true,
  dob,
  doc_last4: "4321",
  legal_name: "Asha Rao",
  gender: "woman",
  selfie_base64: photo.toString("base64"),
});

const made = [];
const cityWasOpen = psql("select is_open from public.cities where code = 'blr'") === "t";
let reviewerId = null;
const blockedBefore = psql("select coalesce(string_agg(phone_hash, ','), '') from public.blocked_phones");
try {
  psql("update public.cities set is_open = true where code = 'blr'");

  const config = await call("/rest/v1/rpc/get_public_config");
  check("public config is readable before sign-in",
    config.body?.verification_mode === "manual" && config.body?.min_join_age === 21, config.body);

  // Verification
  const member = await admitted();
  made.push(member);
  const started = await invoke(member, "verification-start");
  check("verification starts", started.body?.provider === "sandbox", started.body);
  const ref = started.body.sdk_config.ref;

  const forged = await webhook(passResult(ref, "1996-02-03"), "not-the-secret");
  check("a forged result is refused", forged.status === 401, forged.body);
  const result = await webhook(passResult(ref, "1996-02-03"));
  check("the provider's result is applied", result.status === 200, result.body);
  const route = (await rpc(member, "get_onboarding")).body;
  check("next are the basics", route.next_route === "/onboarding/basics", route);
  const again = await invoke(member, "verification-start");
  check("no second verification", again.body?.error?.code === "already_verified", again.body);

  // Basics
  const area = psql("select id from public.areas where city_code = 'blr' order by name limit 1");
  const basics = await call(`/rest/v1/profiles?id=eq.${member.id}`, {
    token: member.token,
    method: "PATCH",
    body: {
      first_name: "Asha",
      gender: "woman",
      interested_in: ["man"],
      city_code: "blr",
      area_id: area,
      intent: "serious",
    },
  });
  check("basic details save", basics.status < 300, basics.body);
  const next = (await rpc(member, "get_onboarding")).body;
  check("then the interview", next.next_route === "/onboarding/interview/1", next);
  const hidden = await call("/rest/v1/profiles?select=reliability", {
    token: member.token,
    method: "GET",
  });
  check("hidden scores are not readable", hidden.status === 403, hidden.body);
  const contact = await call(`/rest/v1/profiles?id=eq.${member.id}`, {
    token: member.token,
    method: "PATCH",
    body: { job_title: "call 98765 43210" },
  });
  check("contact details are refused in profile fields",
    contact.body?.message === "contains_contact_details", contact.body);

  // Interview and preferences
  const questions = (await call("/rest/v1/interview_questions?select=id,kind,options", {
    token: member.token,
    method: "GET",
  })).body;
  for (const q of questions) {
    const saved = await rpc(member, "save_interview_answer", {
      question_id: q.id,
      choice_ids: ["single", "multi"].includes(q.kind) ? [q.options[0].id] : null,
      scale_value: q.kind === "scale" ? 4 : null,
      written: q.kind === "written" ? "Long walks, home food and a book I can't put down." : null,
    });
    if (saved.status >= 300) check(`answer ${q.id}`, false, saved.body);
  }
  const preferences = await rpc(member, "save_preferences", {
    items: [{ attribute: "age", importance: "must", value: { min: 26, max: 36 } }],
  });
  check("preferences save", preferences.status === 200, preferences.body);
  const submitted = await rpc(member, "submit_interview", {});
  check("interview submitted", submitted.body?.state === "interview_done", submitted.body);

  // Photos
  const upload = async (position) => {
    const id = randomUUID();
    const put = await call(`/storage/v1/object/photos/${member.id}/${id}.jpg`, {
      token: member.token,
      raw: photo,
      headers: { "content-type": "image/jpeg" },
    });
    if (put.status !== 200) throw new Error(`upload: ${JSON.stringify(put.body)}`);
    return { id, done: await invoke(member, "photo-upload-complete", { photo_id: id, position }) };
  };
  const first = await upload(0);
  check("a photo waits for review", first.done.body?.moderation === "pending", first.done.body);
  await upload(1);
  await upload(2);

  const paths = psql(
    `select string_agg(storage_path, ',' order by position) from public.photos where user_id = '${member.id}'`,
  ).split(",");
  check("three checked copies are recorded", paths.length === 3, paths);
  const stored = await fetch(`${env.API_URL}/storage/v1/object/authenticated/photos/${paths[0]}`, {
    headers: { apikey: env.PUBLISHABLE_KEY, authorization: `Bearer ${member.token}` },
  });
  const bytes = Buffer.from(await stored.arrayBuffer());
  check("the stored copy has no camera or location data",
    stored.status === 200 && !bytes.includes("E2ECAMERA") && bytes.length < photo.length,
    { status: stored.status, size: bytes.length });
  const sneaky = await call(`/storage/v1/object/photos/${member.id}/checked/${randomUUID()}.jpg`, {
    token: member.token,
    raw: photo,
    headers: { "content-type": "image/jpeg" },
  });
  check("members cannot write where checked photos live", sneaky.status >= 400, sneaky.body);
  const leftovers = psql(
    `select count(*) from storage.objects where bucket_id = 'photos' and name like '${member.id}/%' and name not like '%/checked/%'`,
  );
  check("the uploads themselves are removed", leftovers === "0", leftovers);

  // Prompts and submission
  const prompts = psql("select id from public.prompts order by sort limit 3").split("\n");
  for (const [position, prompt_id] of prompts.entries()) {
    await rpc(member, "save_prompt", {
      position,
      prompt_id,
      answer: "Filter coffee, then a slow walk in the park.",
    });
  }
  const profile = await rpc(member, "submit_profile", {});
  check("profile submitted", profile.body?.state === "profile_submitted", profile.body);

  // Staff review
  const email = `reviewer-${Date.now()}@e2e.test`;
  const password = randomUUID();
  const created = await call("/auth/v1/admin/users", {
    token: env.SECRET_KEY,
    headers: { apikey: env.SECRET_KEY },
    body: { email, password, email_confirm: true },
  });
  reviewerId = created.body.id;
  psql(`insert into public.staff_roles (user_id, role) values ('${reviewerId}', 'reviewer')`);
  const reviewer = {
    token: (await call("/auth/v1/token?grant_type=password", { body: { email, password } }))
      .body.access_token,
  };
  const queue = (await rpc(reviewer, "admin_review_queue", {})).body;
  const item = queue.find((p) => p.user_id === member.id);
  check("the reviewer sees the profile", item?.photos.length === 3, queue);
  const signed = await call(`/storage/v1/object/sign/photos/${item.photos[0].path}`, {
    token: reviewer.token,
    body: { expiresIn: 60 },
  });
  check("and can open its photos", signed.status === 200, signed.body);
  const decision = await rpc(reviewer, "admin_review_profile", {
    user_id: member.id,
    decision: "approve",
  });
  check("approval", decision.body?.state === "approved", decision.body);

  // Under 21
  const young = await admitted();
  made.push(young);
  const youngRef = (await invoke(young, "verification-start")).body.sdk_config.ref;
  const refused = await webhook(passResult(youngRef, yearsAgo(20)));
  check("an under-age result is accepted", refused.status === 200, refused.body);
  const left = psql(`select
      (select count(*) from auth.users where id = '${young.id}') || ',' ||
      (select count(*) from public.profiles where id = '${young.id}') || ',' ||
      (select count(*) from public.waitlist where phone_e164 = '${young.phone}') || ',' ||
      (select count(*) from storage.objects where name like '${young.id}/%')`);
  check("account, waitlist entry and files are erased", left === "0,0,0,0", left);
  const retry = await call("/auth/v1/otp", { body: { phone: young.phone } });
  check("and the number can't sign up again", retry.status >= 400, retry.body);

  // Scheduled functions
  const orphan = `${member.id}/${randomUUID()}.jpg`;
  await call(`/storage/v1/object/photos/${orphan}`, {
    token: member.token,
    raw: photo,
    headers: { "content-type": "image/jpeg" },
  });
  psql(`update storage.objects set created_at = now() - interval '2 days'
        where bucket_id = 'photos' and name like '${member.id}/%'`);
  const purged = await call("/functions/v1/purge-files", {
    headers: { "x-cron-secret": secrets.CRON_SECRET },
  });
  const after = psql(`select count(*) filter (where name = '${orphan}') || ',' || count(*)
    from storage.objects where bucket_id = 'photos' and name like '${member.id}/%'`);
  check("abandoned uploads are purged and profile photos kept",
    purged.body?.uploads_deleted >= 1 && after === "0,3", { purged: purged.body, after });
  const noSecret = await call("/functions/v1/purge-files");
  check("scheduled functions need the cron secret", noSecret.status === 401, noSecret.body);
  const embed = await call("/functions/v1/embed-answers", {
    headers: { "x-cron-secret": secrets.CRON_SECRET },
  });
  check("embedding is skipped without a key", embed.body?.skipped === "not_configured", embed.body);

  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('http://supabase_kong_mila:8000', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);
  const request = psql("select public.invoke_edge_function('purge-files')");
  let status = "";
  for (let attempt = 0; attempt < 20 && !status; attempt++) {
    await sleep(500);
    status = psql(`select status_code from net._http_response where id = ${request}`);
  }
  check("the database can call a function on a schedule", status === "200", status);
} finally {
  const ids = [...made.map((m) => m.id), reviewerId].filter(Boolean).map((id) => `'${id}'`);
  const keep = blockedBefore.split(",").map((h) => `'${h}'`).join(",");
  psql(`set storage.allow_delete_query = 'true';
        delete from storage.objects where split_part(name, '/', 1) in (${ids.join(",") || "''"});
        delete from public.waitlist where phone_e164 in (${made.map((m) => `'${m.phone}'`).join(",") || "''"});
        delete from public.blocked_phones where phone_hash not in (${keep});
        delete from vault.secrets where name in ('project_url', 'cron_secret');
        delete from auth.users where id::text in (${ids.join(",") || "''"});
        update public.cities set is_open = ${cityWasOpen} where code = 'blr';`);
}
finish();
