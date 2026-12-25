// Sign-in hardening and identity checks through a real local stack: the lock on
// guessed codes, who may sign up, limits on paid texts, a manual check from
// selfie to id_verified, an under-age refusal, the Cashfree path against its
// stand-in, the staff second factor and invitations.
// Run with the local stack up: npm run e2e:verification
import { createHash, createHmac, randomInt, randomUUID } from "node:crypto";
import {
  INTERNAL_API,
  check,
  client,
  finish,
  functionEnv,
  photo,
  psql,
  received,
  signInByPhone,
  sleep,
  smsCode,
  stackEnv,
  staffUser,
  startFakes,
  until,
  noticeVersion,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
const invoke = (user, name, body, headers) =>
  call(`/functions/v1/${name}`, { token: user.token, body, headers });
// The function the proxy sends /auth/v1/verify to.
const verify = (body, headers) => call("/functions/v1/auth-verify", { body, headers });
const newPhone = () => `+9198${String(randomInt(1e8)).padStart(8, "0")}`;
const yearsAgo = (years) => {
  const date = new Date();
  date.setFullYear(date.getFullYear() - years);
  return date.toISOString().slice(0, 10);
};
const setting = (key) => psql(`select value from public.app_config where key = '${key}'`);
const set = (key, json) =>
  psql(`update public.app_config set value = '${json}' where key = '${key}'`);

async function admitted() {
  const user = await signInByPhone(call);
  await rpc(user, "accept_consents", { notice_version: noticeVersion(), purposes: ["core_service"] });
  await rpc(user, "join_waitlist", { city_code: "blr", gender: "woman" });
  return user;
}

function sendSelfie(user, ref, bytes = photo, key = randomUUID()) {
  const form = new FormData();
  form.set("ref", ref);
  form.set("selfie", new Blob([bytes], { type: "image/jpeg" }), "selfie.jpg");
  return call("/functions/v1/verification-selfie", {
    token: user.token,
    raw: form,
    headers: { "idempotency-key": key },
  });
}

/** RFC 6238, as an authenticator app computes it. */
function totp(secret) {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
  const bits = [...secret.replace(/=+$/, "")]
    .map((c) => alphabet.indexOf(c).toString(2).padStart(5, "0"))
    .join("");
  const key = Buffer.from(bits.match(/.{8}/g).map((b) => parseInt(b, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const mac = createHmac("sha1", key).update(counter).digest();
  const offset = mac.at(-1) & 15;
  return String((mac.readUInt32BE(offset) & 0x7fffffff) % 1e6).padStart(6, "0");
}

await startFakes();
const made = [];
const staff = [];
const emails = [];
const partnerId = randomUUID();
const before = Object.fromEntries(
  ["verification_mode", "site_url", "staff_mfa_required", "sms_daily_cap", "sms_ip_hourly_cap"]
    .map((key) => [key, setting(key)]),
);
const blockedBefore = psql(
  "select coalesce(string_agg(phone_hash, ','), '') from public.blocked_phones",
);

const cityWasOpen = psql("select is_open from public.cities where code = 'blr'") === "t";
try {
  psql("update public.cities set is_open = true where code = 'blr'");
  set("verification_mode", '"manual"');
  set("site_url", '"http://localhost:3000"');
  set("staff_mfa_required", "false");
  set("sms_daily_cap", "100000");
  set("sms_ip_hourly_cap", "1000");
  psql(`delete from public.sms_sends; delete from public.rate_limits where bucket = 'auth_verify';
        delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);

  // --- Who may create an account ----------------------------------------------
  const stranger = `stranger-${randomInt(1e9)}@e2e.test`;
  emails.push(stranger);
  const signup = await call("/auth/v1/signup", {
    body: { email: stranger, password: randomUUID() },
  });
  check("an email sign-up without an invitation is refused", signup.status === 403, signup.body);
  const emailOtp = await call("/auth/v1/otp", { body: { email: stranger, create_user: true } });
  check("and so is a sign-in code to a new address", emailOtp.status === 403, emailOtp.body);
  const foreign = await call("/auth/v1/otp", { body: { phone: "+14155550123" } });
  check("only Indian mobiles can sign up", foreign.status === 403, foreign.body);

  // --- Five wrong codes -------------------------------------------------------
  const phone = newPhone();
  const digits = phone.slice(1);
  await call("/auth/v1/otp", { body: { phone } });
  const code = await smsCode(phone);
  made.push({ phone });
  const wrong = code === "000000" ? "111111" : "000000";
  const tries = [];
  for (const written of [phone, digits, `+91 ${digits.slice(2)}`, phone, digits]) {
    tries.push((await verify({ type: "sms", phone: written, token: wrong })).status);
  }
  check("five wrong codes are refused by Auth", tries.every((s) => s === 403), tries);
  const locked = await verify({ type: "sms", phone, token: code });
  check("then even the right code is refused", locked.status === 429 &&
    locked.body?.error_code === "over_request_rate_limit", locked.body);

  // The same code, offered as a hash that names no number.
  const hash = createHash("sha224").update(digits + code).digest("hex");
  for (const type of ["signup", "email", "invite"]) {
    const sneaky = await verify({ type, token_hash: hash });
    check(`a hashed code (${type}) doesn't get round the lock`,
      sneaky.status === 403 && !sneaky.body?.access_token, sneaky.body);
  }
  const clicked = await fetch(
    `${env.API_URL}/functions/v1/auth-verify?token=${hash}&type=signup`,
    { headers: { apikey: env.PUBLISHABLE_KEY }, redirect: "manual" },
  );
  check("nor does it as a link", clicked.status === 403 && !clicked.headers.get("location"),
    { status: clicked.status });

  const other = newPhone();
  await call("/auth/v1/otp", { body: { phone: other } });
  made.push({ phone: other });
  const fine = await verify({ type: "sms", phone: other, token: await smsCode(other) });
  check("another number signs in through the lock", Boolean(fine.body?.access_token), fine.body);

  // --- Paid texts --------------------------------------------------------------
  set("sms_ip_hourly_cap", "0");
  const perIp = await call("/auth/v1/otp", { body: { phone: newPhone() } });
  check("one address has an hourly limit on codes",
    perIp.status === 429 && perIp.body?.msg?.includes("network"), perIp.body);
  set("sms_ip_hourly_cap", "1000");
  const asked = Number(psql("select count(*) from public.sms_sends"));
  // New numbers' part of the day used: the answer is that of a sent code.
  set("sms_daily_cap", String(asked));
  const unsent = newPhone();
  made.push({ phone: unsent });
  const quiet = await call("/auth/v1/otp", { body: { phone: unsent } });
  await sleep(2000);
  check("past their part of the day a new number is told a code was sent, and none is",
    quiet.status === 200 && !(await received("sms")).some((m) => m.to === unsent), quiet);
  // Nobody may ask once requests are at twice the day's limit.
  set("sms_daily_cap", String(Math.floor(asked / 2)));
  const capped = await call("/auth/v1/otp", { body: { phone: newPhone() } });
  check("and there is a daily limit for everyone", capped.status === 503, capped.body);
  check("which raises an alert", psql(`select count(*) from public.ops_alerts
    where dedupe_key like 'sms_cap:%' and resolved_at is null`) === "1",
    psql("select kind, dedupe_key from public.ops_alerts where kind like 'sms%'"));
  set("sms_daily_cap", "100000");
  psql("delete from public.ops_alerts where kind like 'sms_cap%'");

  // --- A manual check, selfie to id_verified ------------------------------------
  const member = await admitted();
  made.push(member);
  const before1 = (await rpc(member, "get_verification")).body;
  check("nothing has been checked yet",
    before1.status === "none" && before1.step === "start" && before1.attempts_left === 3, before1);
  const started = await invoke(member, "verification-start");
  check("a manual check starts", started.body?.provider === "manual" &&
    started.body.sdk_config.steps.join() === "selfie,call" &&
    started.body.sdk_config.call_window === "10:00-20:00", started.body);
  const ref = started.body.sdk_config.ref;
  const early = (await rpc(member, "get_verification")).body;
  check("it waits for a selfie", early.status === "pending" && early.step === "selfie", early);

  const bad = await sendSelfie(member, ref, Buffer.from("GIF89a"));
  check("only a photo is accepted", bad.body?.error?.code === "invalid_image", bad.body);
  const key = randomUUID();
  const sent = await sendSelfie(member, ref, photo, key);
  check("the selfie is taken", sent.body?.step === "call", sent.body);
  const replay = await sendSelfie(member, ref, photo, key);
  check("a repeat gets the same answer", replay.body?.step === "call", replay.body);
  const second = await sendSelfie(member, ref);
  check("and a new one is refused", second.body?.error?.code === "already_done", second.body);
  const resumed = await invoke(member, "verification-start");
  check("starting again carries on the same check", resumed.body?.sdk_config?.ref === ref &&
    psql(`select count(*) from public.verifications where user_id = '${member.id}'`) === "1",
    resumed.body);

  const safety = await staffUser(call, env, "safety");
  staff.push(safety.id);
  const queue = (await rpc(safety, "admin_verification_queue", {})).body;
  const item = queue.find?.((q) => q.user_id === member.id);
  check("staff see it waiting, with the number to call",
    item?.phone_e164 === member.phone && item.step === "call" && item.selfie_path, queue);
  const signed = await call(`/storage/v1/object/sign/selfies/${item?.selfie_path}`, {
    token: safety.token,
    body: { expiresIn: 60 },
  });
  check("and can see the selfie", signed.status === 200, signed.body);
  const peek = await call(`/storage/v1/object/sign/selfies/${item?.selfie_path}`, {
    token: member.token,
    body: { expiresIn: 60 },
  });
  check("which members can't", peek.status >= 400, peek.body);
  const asMember = await rpc(member, "admin_verify_member", {
    verification_id: item.verification_id,
    decision: "pass",
  });
  check("nobody passes themselves", asMember.body?.message === "not_allowed", asMember.body);

  const decide = (verificationId, fields) =>
    rpc(safety, "admin_verify_member", { verification_id: verificationId, ...fields });
  const noDob = await decide(item.verification_id, { decision: "pass" });
  check("a pass needs the date of birth", noDob.body?.message === "dob_required", noDob.body);
  const fullNumber = await decide(item.verification_id, {
    decision: "pass", dob: "1996-02-03", doc_kind: "aadhaar", doc_last4: "123456789012",
    face_matches: true,
  });
  check("a whole ID number is refused", fullNumber.body?.message === "last4_only",
    fullNumber.body);
  const passed = await decide(item.verification_id, {
    decision: "pass", dob: "1996-02-03", legal_name: "Asha Rao", doc_kind: "aadhaar",
    doc_last4: "4321", face_matches: true,
  });
  check("the check passes", passed.body?.state === "id_verified", passed.body);
  const after1 = (await rpc(member, "get_verification")).body;
  check("the member sees it", after1.status === "passed" && after1.step === "done", after1);
  const route = (await rpc(member, "get_onboarding")).body;
  check("and goes on to the basics", route.next_route === "/onboarding/basics", route);

  // --- Under 21 on the call ------------------------------------------------------
  const young = await admitted();
  made.push(young);
  const youngStart = (await invoke(young, "verification-start")).body;
  await sendSelfie(young, youngStart.sdk_config.ref);
  const youngItem = (await rpc(safety, "admin_verification_queue", {})).body
    .find((q) => q.user_id === young.id);
  const removed = await decide(youngItem.verification_id, { decision: "fail", dob: yearsAgo(20) });
  check("an under-age date of birth removes the account", removed.body?.state === "removed",
    removed.body);
  const gone = await until(() => psql(`select
      (select count(*) from auth.users where id = '${young.id}') +
      (select count(*) from storage.objects where name like '${young.id}/%')`) === "0", 30);
  check("the account and its selfie are erased", Boolean(gone));
  // Half a minute after they last asked.
  psql("update public.sms_sends set created_at = created_at - interval '31 seconds'");
  await fetch(`http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}/sent`, { method: "DELETE" });
  const again = await call("/auth/v1/otp", { body: { phone: young.phone } });
  await sleep(2000);
  check("and the number can't come back: it is answered like any other and gets no code",
    again.status === 200 && !(await received("sms")).some((m) => m.to === young.phone), again);

  // --- Cashfree, against its stand-in ------------------------------------------------
  const fake = (says) => fetch(`http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}/cashfree/settings`, {
    method: "POST",
    body: JSON.stringify(says),
  });
  await fake({});
  set("verification_mode", '"cashfree"');
  const digi = await admitted();
  made.push(digi);
  const digiStart = (await invoke(digi, "verification-start")).body;
  check("a Cashfree check opens a DigiLocker link", digiStart.provider === "cashfree" &&
    digiStart.sdk_config.digilocker_url &&
    digiStart.sdk_config.return_url === "http://localhost:3000/verified", digiStart);
  const digiSelfie = await sendSelfie(digi, digiStart.sdk_config.ref);
  check("the selfie passes the liveness check", digiSelfie.body?.step === "digilocker",
    digiSelfie.body);
  const nudge = await call("/functions/v1/verification-webhook", { body: { anything: true } });
  check("Cashfree's call is only a nudge", nudge.status === 200, nudge.body);
  const digiDone = await until(async () => {
    const state = (await rpc(digi, "get_verification")).body;
    return state.status === "passed" ? state : null;
  }, 90, 2000);
  check("the record is read back and passes", Boolean(digiDone), digiDone);

  await fake({ score: 0.6 });
  const doubt = await admitted();
  made.push(doubt);
  const doubtStart = (await invoke(doubt, "verification-start")).body;
  await sendSelfie(doubt, doubtStart.sdk_config.ref);
  await call("/functions/v1/verification-webhook", { body: {} });
  const handed = await until(async () => {
    const state = (await rpc(doubt, "get_verification")).body;
    return state.step === "call" ? state : null;
  }, 90, 2000);
  check("a doubtful match goes to a person", handed?.status === "pending", handed);
  await fake({});
  set("verification_mode", '"manual"');

  // --- The staff second factor --------------------------------------------------------
  const owner = await staffUser(call, env, "owner");
  staff.push(owner.id);
  set("staff_mfa_required", "true");
  const refused = await rpc(owner, "admin_home", {});
  check("a password alone is not enough once it is required",
    refused.body?.message === "not_allowed", refused.body);
  const engine = await invoke(owner, "engine-trigger", { kind: "manual", city_code: "blr" });
  check("for functions too", engine.status === 403, engine.body);
  const ownRow = await call(`/rest/v1/staff_roles?select=role&user_id=eq.${owner.id}`, {
    token: owner.token,
    method: "GET",
  });
  check("but they can see they are staff", ownRow.body?.[0]?.role === "owner", ownRow.body);

  const factor = await call("/auth/v1/factors", {
    token: owner.token,
    body: { factor_type: "totp", friendly_name: "phone" },
  });
  const challenge = await call(`/auth/v1/factors/${factor.body.id}/challenge`, {
    token: owner.token,
  });
  const aal2 = await call(`/auth/v1/factors/${factor.body.id}/verify`, {
    token: owner.token,
    body: { challenge_id: challenge.body.id, code: totp(factor.body.totp.secret) },
  });
  const boss = { id: owner.id, token: aal2.body?.access_token };
  const home = await rpc(boss, "admin_home", {});
  check("with the authenticator code they are in", home.status === 200, home.body);
  const list = (await rpc(boss, "admin_staff", {})).body;
  check("the owner sees who is staff",
    list.find?.((s) => s.user_id === owner.id)?.mfa === true, list);

  // --- Invitations ---------------------------------------------------------------------
  const invite = (user, body) => invoke(user, "admin-invite-user", body);
  const colleague = `colleague-${randomInt(1e9)}@e2e.test`;
  emails.push(colleague);
  const notOwner = await invite(safety, { email: colleague, kind: "staff", role: "owner" });
  check("only an owner invites", notOwner.status === 403, notOwner.body);
  const invited = await invite(boss, { email: colleague, kind: "staff", role: "reviewer" });
  check("an owner invites a colleague", invited.body?.invited === true, invited.body);
  const mail = (await received("email")).findLast((m) => m.to.includes(colleague));
  const link = invited.body?.link ?? mail?.text.match(/http\S+token_hash=\S+/)?.[0];
  const token = link && new URL(link).searchParams.get("token_hash");
  check("who gets a sign-in link", Boolean(token), { link, mail });
  const opened = await verify({ type: "magiclink", token_hash: token });
  check("that works through the lock", Boolean(opened.body?.access_token), opened.body);
  staff.push(opened.body?.user?.id);
  const reused = await verify({ type: "magiclink", token_hash: token });
  check("once", !reused.body?.access_token, reused.body);
  check("with the role given", psql(`select role from public.staff_roles
    where user_id = '${opened.body?.user?.id}' and revoked_at is null`) === "reviewer");
  const twice = await invite(boss, { email: colleague, kind: "staff", role: "reviewer" });
  check("no second invitation", twice.body?.error?.code === "already_member", twice.body);
  await rpc(boss, "admin_staff_revoke", { user_id: opened.body?.user?.id, role: "reviewer" });
  check("an owner takes a role away", psql(`select count(*) from public.staff_roles
    where user_id = '${opened.body?.user?.id}' and revoked_at is null`) === "0");

  psql(`insert into public.partners (id, name, kind, city_code, contact_email)
        values ('${partnerId}', 'Third Wave', 'cafe', 'blr', 'partner@e2e.test')`);
  const cafe = `cafe-${randomInt(1e9)}@e2e.test`;
  emails.push(cafe);
  const partner = await invite(boss, { email: cafe, kind: "partner", partner_id: partnerId });
  check("and a partner", partner.body?.invited === true && psql(`select count(*)
    from public.partner_users where partner_id = '${partnerId}'`) === "1", partner.body);
} finally {
  await fetch(`http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}/cashfree/settings`, {
    method: "POST",
    body: "{}",
  }).catch(() => {});
  for (const [key, value] of Object.entries(before)) set(key, value.replaceAll("'", "''"));
  const ids = [...made.map((m) => m.id), ...staff].filter(Boolean).map((id) => `'${id}'`);
  const phones = made.map((m) => `'${m.phone}'`).join(",") || "''";
  const digits = made.map((m) => `'${m.phone.slice(1)}'`).join(",") || "''";
  const addresses = emails.map((e) => `'${e}'`).join(",") || "''";
  const keep = blockedBefore.split(",").map((h) => `'${h}'`).join(",");
  psql(`set storage.allow_delete_query = 'true';
        delete from storage.objects where split_part(name, '/', 1) in (${ids.join(",") || "''"});
        delete from public.waitlist where phone_e164 in (${phones});
        delete from public.blocked_phones where phone_hash not in (${keep});
        delete from public.rate_limits where bucket = 'auth_verify';
        delete from public.sms_sends;
        delete from vault.secrets where name in ('project_url', 'cron_secret');
        update public.cities set is_open = ${cityWasOpen} where code = 'blr';
        delete from public.partner_users where partner_id = '${partnerId}';
        delete from public.partners where id = '${partnerId}';
        delete from public.invited_emails where email in (${addresses});
        delete from auth.users where id::text in (${ids.join(",") || "''"})
          or phone in (${digits}) or email in (${addresses});`);
  await sleep(0);
}
finish();
