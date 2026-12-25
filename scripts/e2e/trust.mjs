// A banned face and a new selfie asked of a verified member, through a real local
// stack: the functions, storage and the staff calls. With
// PHOTO_MODERATION=rekognition (REKOGNITION_BASE_URL at the stand-in, any AWS
// keys) the provider's side runs; without it, the compare-by-eye route.
// Run with the local stack up: npm run e2e:trust
import { randomUUID } from "node:crypto";
import {
  check,
  client,
  finish,
  functionEnv,
  noticeVersion,
  photo,
  psql,
  setUpMember,
  signInByPhone,
  stackEnv,
  staffUser,
  startFakes,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const provider = secrets.PHOTO_MODERATION === "rekognition";
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });
const scheduled = (name) =>
  call(`/functions/v1/${name}`, { headers: { "x-cron-secret": secrets.CRON_SECRET } });
const setting = (key) => psql(`select value from public.app_config where key = '${key}'`);
const set = (key, json) =>
  psql(`update public.app_config set value = '${json}' where key = '${key}'`);

/** The same small picture with a mark of its own: a different "face". */
function face(tag) {
  const data = Buffer.from(tag);
  const head = Buffer.from([0xff, 0xe9, 0, 0]);
  head.writeUInt16BE(data.length + 2, 2);
  return Buffer.concat([photo.subarray(0, 2), head, data, photo.subarray(2)]);
}

function sendSelfie(user, ref, bytes) {
  const form = new FormData();
  form.set("ref", ref);
  form.set("selfie", new Blob([bytes], { type: "image/jpeg" }), "selfie.jpg");
  return call("/functions/v1/verification-selfie", {
    token: user.token,
    raw: form,
    headers: { "idempotency-key": randomUUID() },
  });
}

/** A new member who has taken the first selfie and waits for the call. */
async function applicant(tag) {
  const user = await signInByPhone(call);
  await rpc(user, "accept_consents", {
    notice_version: noticeVersion(),
    purposes: ["core_service"],
  });
  await rpc(user, "join_waitlist", { city_code: "blr", gender: "woman" });
  const started = await call("/functions/v1/verification-start", {
    token: user.token,
    headers: { "idempotency-key": randomUUID() },
  });
  const sent = await sendSelfie(user, started.body?.sdk_config?.ref, face(tag));
  if (sent.status !== 200) throw new Error(`selfie: ${JSON.stringify(sent.body)}`);
  const id = psql(`select id from public.verifications where user_id = '${user.id}'`);
  return { ...user, verification: id };
}

/** A staff member reads a stored picture with their own token. */
async function download(user, bucket, path) {
  const response = await fetch(`${env.API_URL}/storage/v1/object/${bucket}/${path}`, {
    headers: { apikey: env.PUBLISHABLE_KEY, authorization: `Bearer ${user.token}` },
  });
  return response.ok ? Buffer.from(await response.arrayBuffer()) : null;
}

await startFakes();
const before = Object.fromEntries(
  ["verification_mode", "staff_mfa_required", "sms_daily_cap", "sms_ip_hourly_cap"]
    .map((key) => [key, setting(key)]),
);
const cityWasOpen = psql("select is_open from public.cities where code = 'blr'") === "t";
const made = [];
let safety;
try {
  psql("update public.cities set is_open = true where code = 'blr'");
  set("verification_mode", '"manual"');
  set("staff_mfa_required", "false");
  set("sms_daily_cap", "100000");
  set("sms_ip_hourly_cap", "1000");
  safety = await staffUser(call, env, "safety");
  // Every run uses pictures of its own.
  const run = randomUUID();

  // --- A ban keeps a face aside ----------------------------------------------
  const bad = await applicant(`bad-${run}`);
  made.push(bad);
  const banned = await rpc(safety, "admin_ban", {
    user_id: bad.id,
    reason: "Threatened another member.",
  });
  check("staff ban the member", banned.body?.state === "banned", banned.body);
  const kept = await scheduled("banned-faces");
  check("the scheduled function takes the face", kept.body?.done >= 1, kept.body);
  const [faceId, path, providerId] = psql(
    `select id, image_path, coalesce(face_id, '') from public.banned_faces
     where banned_user_id = '${bad.id}'`,
  ).split("|");
  check("one picture of them is kept", path === `${faceId}.jpg`, path);
  check(
    provider ? "and added to the provider's banned faces" : "with no provider, only kept",
    provider ? providerId !== "" : providerId === "",
    providerId,
  );
  const shown = await rpc(safety, "admin_banned_face_path", { face_id: faceId });
  const picture = await download(safety, "banned-faces", shown.body);
  check("safety staff can look at it", picture?.includes(Buffer.from(`bad-${run}`)), shown.body);
  check("its owner cannot", (await download(bad, "banned-faces", path)) === null, path);

  // --- The same face on a new number ------------------------------------------
  const back = await applicant(`bad-${run}`);
  made.push(back);
  const found = await rpc(safety, "admin_face_check", { selfie_id: back.verification });
  if (provider) {
    check(
      "the returning face is matched to the banned account",
      found.body?.matches?.[0]?.member_id === bad.id,
      found.body,
    );
  } else {
    check(
      "without a provider the banned picture is there to compare",
      found.body?.look_alikes?.some((f) => f.id === faceId),
      found.body,
    );
  }
  const clean = await applicant(`clean-${run}`);
  made.push(clean);
  const none = await rpc(safety, "admin_face_check", { selfie_id: clean.verification });
  check("another face matches nothing", none.body?.matches?.length === 0, none.body);

  // --- A verified member asked again ------------------------------------------
  const ana = await signInByPhone(call);
  made.push(ana);
  setUpMember(ana.id, "Ana", "woman");
  const asked = await rpc(safety, "admin_ask_new_selfie", {
    user_id: ana.id,
    note: "A photo looks like someone else.",
  });
  const checkId = asked.body?.check_id;
  check("staff ask for a new selfie", !!checkId, asked.body);
  let standing = await rpc(ana, "get_standing", {});
  check("the member sees it, and that introductions wait", standing.body?.new_selfie?.held === true &&
    standing.body.new_selfie.id === checkId, standing.body);
  const first = await sendSelfie(ana, checkId, face(`bad-${run}`));
  check("they send it the way the first one was sent", first.body?.step === "call", first.body);
  const again = await sendSelfie(ana, checkId, face(`ana-${run}`));
  check("and not twice", again.status === 400 && again.body?.error?.code === "already_done",
    again.body);
  const detail = await rpc(safety, "admin_face_check", { selfie_id: checkId });
  if (provider) {
    check("a later selfie is compared too", detail.body?.matches?.[0]?.member_id === bad.id,
      detail.body);
  }
  const selfiePath = await rpc(safety, "admin_selfie_check_path", { check_id: checkId });
  check("staff can look at the new selfie",
    (await download(safety, "selfies", selfiePath.body))?.includes(Buffer.from(`bad-${run}`)),
    selfiePath.body);
  await rpc(safety, "admin_decide_selfie_check", {
    check_id: checkId,
    passed: false,
    note: "That picture is not of you.",
  });
  const retake = await sendSelfie(ana, checkId, face(`ana-${run}`));
  check("refused, they take another", retake.body?.step === "call", retake.body);
  const cleared = await rpc(safety, "admin_face_check", { selfie_id: checkId });
  check("which replaces what the last one matched", cleared.body?.matches?.length === 0,
    cleared.body);
  await rpc(safety, "admin_decide_selfie_check", { check_id: checkId, passed: true });
  standing = await rpc(ana, "get_standing", {});
  check("accepted, nothing is left to do", standing.body?.new_selfie === undefined, standing.body);

  // --- The copy of their data ---------------------------------------------------
  const wanted = await call("/functions/v1/export-my-data", {
    token: ana.token,
    headers: { "idempotency-key": randomUUID() },
  });
  await scheduled("export-build");
  const file = psql(
    `select file_path from public.data_requests where user_id = '${ana.id}' and kind = 'export'`,
  );
  const copy = file
    ? (await call(`/storage/v1/object/exports/${file}`, {
      method: "GET",
      token: env.SECRET_KEY,
      headers: { apikey: env.SECRET_KEY },
    })).body
    : null;
  check("the copy lists the selfie asked for",
    String(copy).includes("New selfies we asked for"), wanted.body);

  // --- An unban takes the face away again ---------------------------------------
  await rpc(safety, "admin_unban", { user_id: bad.id, note: "It was somebody else." });
  const forgot = await scheduled("banned-faces");
  check("the function removes it", forgot.body?.done >= 1, forgot.body);
  check("picture and record are gone",
    psql(`select count(*) from public.banned_faces where id = '${faceId}'`) === "0" &&
      (await download(safety, "banned-faces", path)) === null,
    path);
} finally {
  for (const [key, value] of Object.entries(before)) set(key, value.replaceAll("'", "''"));
  if (!cityWasOpen) psql("update public.cities set is_open = false where code = 'blr'");
  for (const user of [...made, safety].filter(Boolean)) {
    await call(`/auth/v1/admin/users/${user.id}`, {
      method: "DELETE",
      token: env.SECRET_KEY,
      headers: { apikey: env.SECRET_KEY },
    });
  }
  psql("delete from public.banned_faces where banned_at > now() - interval '1 hour'");
}
finish();
