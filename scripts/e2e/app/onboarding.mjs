// A new person in the web build of the member app, from the welcome screen to the
// end of the interview, closing the app along the way. Two ways in: with an
// invite and through the waitlist.
//
//   supabase start, then in apps/mobile:
//     tool/gen.sh
//     flutter build web --release --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/onboarding.mjs      # from the repository root
//
// SHOTS=<folder> keeps screenshots. WEB_DIR points at another build.
// FAKES_PORT moves the SMS stand-in, as supabase/functions/.env then must too.
//
// The server does not have `get_verification` and `verification-selfie` yet
// (backend WP7). While it doesn't, this script answers those two calls itself in
// the shapes of docs/api.md, checks what the app sent, and moves the member on
// with the sandbox provider's signed result. Everything else is the real stack.
import { createHmac, randomInt } from "node:crypto";
import { join } from "node:path";
import { chromium } from "playwright";
import {
  check,
  client,
  finish,
  functionEnv,
  signInByPhone,
  smsCode,
  stackEnv,
  startFakes,
  until,
} from "../lib.mjs";
import { App } from "./driver.mjs";
import { psql, serveApp } from "./support.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
let origin = "";
const shots = process.env.SHOTS;

const newNumber = () => `98${String(randomInt(1e8)).padStart(8, "0")}`;
const state = (digits) =>
  psql(`select p.onboarding_state from public.profiles p
        join auth.users u on u.id = p.id where u.phone = '91${digits}'`);
const idOf = (digits) => psql(`select id from auth.users where phone = '91${digits}'`);

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "*",
  "access-control-allow-methods": "POST, GET, OPTIONS",
};
const answer = (route, body) =>
  route.fulfill(
    route.request().method() === "OPTIONS"
      ? { status: 204, headers: cors }
      : { status: 200, headers: cors, contentType: "application/json", body: JSON.stringify(body) },
  );

/** Whether the server has the manual check of backend WP7. */
async function hasManualCheck() {
  const probe = await call("/rest/v1/rpc/get_verification", { token: env.PUBLISHABLE_KEY });
  return probe.body?.code !== "PGRST202";
}

/** Answers for the two calls the server doesn't have, and records the upload. */
async function standInForManualCheck(context) {
  const seen = { ref: null, uploads: [] };
  await context.route("**/functions/v1/verification-start", async (route) => {
    if (route.request().method() === "OPTIONS") return route.continue();
    const response = await route.fetch();
    seen.ref = (await response.json()).sdk_config?.ref ?? null;
    await route.fulfill({ response });
  });
  await context.route("**/functions/v1/verification-selfie", (route) => {
    const request = route.request();
    if (request.method() === "POST") {
      seen.uploads.push({
        body: request.postDataBuffer() ?? Buffer.alloc(0),
        headers: request.headers(),
      });
    }
    return answer(route, { step: "call" });
  });
  await context.route("**/rest/v1/rpc/get_verification", (route) => {
    const token = route.request().headers().authorization?.split(" ")[1] ?? "";
    const claims = token.split(".")[1];
    const user = claims ? JSON.parse(Buffer.from(claims, "base64url")).sub : null;
    const passed = user &&
      psql(`select onboarding_state <> 'phone_verified' from public.profiles
            where id = '${user}'`) === "t";
    const sent = seen.uploads.length > 0;
    return answer(route, {
      status: passed ? "passed" : sent ? "pending" : "none",
      provider: "manual",
      step: passed ? "done" : sent ? "call" : "start",
      attempts_today: sent ? 1 : 0,
      attempts_left: sent ? 2 : 3,
      failure_reason: null,
      call_window: "10:00-20:00",
      started_at: sent ? new Date().toISOString() : null,
    });
  });
  return seen;
}

/** The sandbox provider saying the person is who they say, as staff would. */
async function pass(ref) {
  const body = JSON.stringify({
    ref,
    status: "passed",
    liveness_passed: true,
    face_match_score: 0.98,
    name_match: true,
    dob: "1996-02-03",
    doc_last4: "4321",
    legal_name: "Asha Rao",
    gender: "woman",
  });
  const at = String(Math.floor(Date.now() / 1000));
  return call("/functions/v1/verification-webhook", {
    raw: body,
    headers: {
      "content-type": "application/json",
      "x-sandbox-timestamp": at,
      "x-sandbox-signature": createHmac("sha256", secrets.SANDBOX_WEBHOOK_SECRET)
        .update(`${at}.${body}`)
        .digest("hex"),
    },
  });
}

/** An invite from a member who is already in Bengaluru. */
async function invite() {
  const inviter = await signInByPhone(call);
  psql(`update public.profiles set city_code = 'blr', onboarding_state = 'active'
        where id = '${inviter.id}'`);
  const code = `E2E${String(randomInt(1e5)).padStart(5, "0")}`;
  psql(`insert into public.invites (code, inviter_id) values ('${code}', '${inviter.id}')`);
  return { code, inviter };
}

async function signIn(app, digits) {
  await app.arrive("/auth/phone");
  await app.type("Mobile number", digits);
  await app.shot("04-phone");
  await app.tap("Send code");
  await app.arrive("/auth/otp");
  const code = await smsCode(`+91${digits}`);
  await app.shot("05-code");
  await app.type("Code from the SMS", code);
}

async function consent(app) {
  await app.arrive("/consent");
  await app.see("Your data, in plain words");
  await app.shot("03-consent");
  await app.tap("Run my account", "switch");
  await app.tap("Agree and continue");
}

/** Answers every question the database has, restarting the app half way. */
async function interview(app) {
  const questions = JSON.parse(psql(
    `select json_agg(json_build_object('id', id, 'kind', kind, 'question', question,
       'options', options) order by sort, id)
     from public.interview_questions where is_active`,
  ));
  const quick = questions.filter((q) => q.kind !== "written");
  const written = questions.filter((q) => q.kind === "written");
  for (const [index, question] of quick.entries()) {
    await app.arrive(`/onboarding/interview/${index + 1}`);
    await app.see(question.question);
    if (question.kind === "single") {
      await app.shot("12-question");
      await app.choose(question.options[0].label);
    } else if (question.kind === "multi") {
      await app.choose(question.options[0].label);
      await app.choose(question.options[1].label);
      await app.shot("13-question-several");
      await app.tap("Next");
    } else {
      await app.choose(/^Agree$/);
    }
    if (index === 2) {
      await app.arrive(`/onboarding/interview/4`);
      await app.restart();
      await app.arrive(`/onboarding/interview/4`);
      check("closing mid-interview resumes at the next question", true);
    }
  }
  for (const [index, question] of written.entries()) {
    await app.arrive(`/onboarding/written/${index + 1}`);
    await app.see(question.question);
    await app.type("Your answer", "Up early, a long walk, then something slow cooked for friends.");
    if (index === 0) await app.shot("14-written");
    await app.tap("Next");
  }
  return questions.length;
}

async function withInvite(context, seen, manual) {
  const { code, inviter } = await invite();
  const digits = newNumber();
  const app = new App(context, origin, shots);

  await app.open("/");
  await app.arrive("/welcome");
  await app.see("One person a week, worth meeting.");
  await app.shot("01-welcome");
  await app.tap("I have an invite");
  await app.arrive("/join");
  await app.type("Invite code", code.toLowerCase());
  await app.tap("Check code");
  await app.see("You're in with an invite to Bengaluru.");
  await app.shot("02-code");
  await app.tap("Continue");
  await consent(app);
  await signIn(app, digits);

  await app.arrive("/onboarding/verify");
  check("signing in records the consent", psql(
    `select count(*) from public.consents where user_id = '${idOf(digits)}'
     and purpose = 'core_service' and granted`,
  ) === "1");
  check("and uses the invite", psql(
    `select redeemed_by = '${idOf(digits)}' from public.invites where code = '${code}'`,
  ) === "t");
  await app.see("Take a selfie", "button");
  await app.shot("06-verify");
  await app.restart();
  await app.arrive("/onboarding/verify");
  check("closing before the check resumes at it", true);

  await app.tap("Take a selfie");
  await app.arrive("/onboarding/verify/selfie");
  await app.tap("Open camera");
  await app.see("Take photo", "button");
  await app.page.waitForFunction(() => {
    const videos = [];
    const walk = (node) => {
      for (const child of node.querySelectorAll("*")) {
        if (child.tagName === "VIDEO") videos.push(child);
        if (child.shadowRoot) walk(child.shadowRoot);
      }
    };
    walk(document);
    return videos.some((video) => video.videoWidth > 0);
  });
  await app.shot("07-camera");
  await app.tap("Take photo");
  await app.see("Use this photo", "button");
  await app.shot("08-selfie");
  await app.tap("Use this photo");
  await app.arrive("/onboarding/verify");

  if (!manual) {
    const [upload] = seen.uploads;
    const body = upload?.body ?? Buffer.alloc(0);
    check("the app uploads once, with an idempotency key",
      seen.uploads.length === 1 && Boolean(upload.headers["idempotency-key"]), seen.uploads.length);
    check("under the attempt's ref",
      Boolean(seen.ref) && body.includes(`name="ref"`) && body.includes(seen.ref), seen.ref);
    const start = body.indexOf(Buffer.from([0xff, 0xd8, 0xff]));
    check("with a JPEG from the camera",
      body.includes(`name="selfie"`) && /image\/jpeg/i.test(body.toString("latin1")) && start > 0,
      body.length);
  }
  await app.see("We'll ring you");
  await app.shot("09-call");
  await app.restart();
  await app.arrive("/onboarding/verify");
  await app.see("We'll ring you");

  if (!manual) {
    const result = await pass(seen.ref);
    check("the identity check passes", result.status === 200, result.body);
  } else {
    psql(`update public.profiles set onboarding_state = 'id_verified', birth_date = '1996-02-03'
          where id = '${idOf(digits)}'`);
  }
  await app.tap("Check again");

  await app.arrive("/onboarding/basics/1");
  await app.type("First name", "Asha");
  await app.choose("Woman");
  await app.shot("10-basics-name");
  await app.tap("Next");
  await app.tap("Yes, that's right");
  await app.arrive("/onboarding/basics/2");
  await app.choose(/^Men$/);
  await app.shot("10-basics-meet");
  await app.tap("Next");
  await app.arrive("/onboarding/basics/3");
  await app.restart();
  await app.arrive("/onboarding/basics/3");
  check("closing during the basics resumes at the first empty one", true);
  await app.tap("Choose");
  await app.choose("Indiranagar");
  await app.shot("10-basics-area");
  await app.tap("Next");
  await app.arrive("/onboarding/basics/4");
  await app.choose("Something serious");
  await app.shot("10-basics-intent");
  await app.tap("Next");
  await app.arrive("/onboarding/basics/5");
  await app.see("A bit more");
  await app.shot("11-basics-about");
  await app.choose(/^Vegetarian$/);
  await app.tap("Save and continue");

  const answered = await interview(app);

  await app.arrive("/onboarding/preferences");
  await app.see("What matters to you");
  await app.see("25 to 35");
  await app.shot("15-preferences");
  await app.restart();
  await app.arrive("/onboarding/preferences");
  check("closing on the preferences resumes there", true);
  await app.choose(/^Must$/);
  await app.shot("16-preferences-must");
  await app.tap("Continue");
  await app.arrive("/onboarding/profile");
  await app.shot("17-next");

  const id = idOf(digits);
  check("the interview is submitted", state(digits) === "interview_done", state(digits));
  check("with every answer", psql(
    `select count(*) from public.interview_answers where user_id = '${id}'`,
  ) === String(answered), answered);
  const profile = psql(
    `select first_name || '|' || gender || '|' || city_code || '|' || intent || '|' || diet
     from public.profiles where id = '${id}'`,
  );
  check("the basics are saved", profile === "Asha|woman|blr|serious|veg", profile);
  const musts = psql(
    `select attribute || '=' || importance from public.preferences where user_id = '${id}'`,
  );
  check("and the age range, as a must", musts.includes("age=must"), musts);
  return { digits, inviter, app };
}

async function throughTheWaitlist(context, returning) {
  const digits = newNumber();
  const app = new App(context, origin, shots);
  await app.open("/");
  await app.arrive("/welcome");
  await app.tap("Join the waitlist");
  await consent(app);
  await signIn(app, digits);

  await app.arrive("/join");
  await app.see("Your city");
  await app.choose("Pune");
  await app.choose(/^Man$/);
  await app.shot("18-waitlist-form");
  await app.tap("Join the waitlist");
  await app.see("You're on the list for Pune");
  await app.shot("19-waitlist-place");
  await app.tap("News about events", "switch");
  const news = await until(
    () => psql(`select granted from public.consents where user_id = '${idOf(digits)}'
                and purpose = 'marketing' order by created_at desc, id desc limit 1`) === "t",
    10,
  );
  check("asking for event news is recorded", Boolean(news));
  await app.restart();
  await app.arrive("/join");
  await app.see("You're on the list for Pune");
  check("closing on the waitlist keeps the place", true);

  psql(`update public.waitlist set admitted_at = now() where phone_e164 = '+91${digits}'`);
  await app.restart();
  // Admission is what onboarding reads: the app goes straight on.
  await app.page.waitForURL((url) => ["/join", "/onboarding/verify"].includes(url.pathname));
  if (app.path() === "/join") {
    await app.see("You're in.");
    await app.shot("20-admitted");
    await app.tap("Continue");
  }
  await app.arrive("/onboarding/verify");
  check("being admitted leads to the identity check", true);
  await app.tap("Sign out");
  await app.arrive("/welcome");
  check("signing out goes back to the start", true);

  // The first person again, on this device.
  await app.tap("I already have an account");
  await signIn(app, returning);
  await app.arrive("/onboarding/profile");
  check("signing in again resumes where the account is", true);
  return { digits, app };
}

const made = [];
const cityWasOpen = psql("select is_open from public.cities where code = 'blr'") === "t";
let server = null;
let browser = null;
try {
  await startFakes();
  server = await serveApp();
  origin = server.url;
  psql("update public.cities set is_open = true where code = 'blr'");
  browser = await chromium.launch({
    args: ["--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream"],
  });
  const manual = await hasManualCheck();
  if (!manual) {
    console.log("NOTE get_verification and verification-selfie are answered by this script:");
    console.log("NOTE the server does not have them yet (backend WP7).");
  }
  const device = {
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    permissions: ["camera"],
    locale: "en-IN",
  };

  const first = await browser.newContext(device);
  const seen = manual ? { ref: null, uploads: [] } : await standInForManualCheck(first);
  const invited = await withInvite(first, seen, manual);
  made.push(invited.digits, invited.inviter.digits.slice(2));

  const second = await browser.newContext(device);
  if (!manual) await standInForManualCheck(second);
  const waited = await throughTheWaitlist(second, invited.digits);
  made.push(waited.digits);

  const errors = [...invited.app.errors, ...waited.app.errors];
  check("no uncaught errors in the browser", errors.length === 0, errors.slice(0, 3));
} catch (error) {
  check("the journey finishes", false, String(error?.stack ?? error));
  if (shots && browser) {
    for (const [index, context] of browser.contexts().entries()) {
      for (const page of context.pages()) {
        await page.screenshot({ path: join(shots, `failed-${index}.png`) });
        console.log(`stopped at ${page.url()}`);
      }
    }
  }
} finally {
  await browser?.close();
  server?.close();
  for (const digits of made) {
    psql(`delete from public.waitlist where phone_e164 = '+91${digits}';
          delete from auth.users where phone = '91${digits}';`);
  }
  if (!cityWasOpen) psql("update public.cities set is_open = false where code = 'blr'");
}
finish();
