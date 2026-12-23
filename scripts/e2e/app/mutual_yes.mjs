// The app in a real browser against the local stack: one member builds a
// profile (photos, crop, prompts) and is approved, a reviewer introduces her to
// another member, both say yes, and the screen is still there with the server
// out of reach.
//
//   supabase start, then in apps/mobile:
//     flutter build web --no-web-resources-cdn \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node scripts/e2e/app/mutual_yes.mjs
//
// SHOTS=<folder> keeps screenshots. WEB_DIR points at another build.
import { randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright";
import { check, finish } from "../lib.mjs";
import {
  call, createMember, createReviewer, env, openApp, picture, press, psql, rpc,
  said, screenText, see, serveApp, sleep,
} from "./support.mjs";

const shots = process.env.SHOTS;
if (shots) mkdirSync(shots, { recursive: true });
const shot = async (page, name) => {
  await sleep(900); // Let transitions settle.
  if (shots) await page.screenshot({ path: `${shots}/${name}.png` });
};

async function until(name, test, timeout = 30_000) {
  const end = Date.now() + timeout;
  for (;;) {
    if (await test()) return;
    if (Date.now() > end) throw new Error(`timed out waiting for ${name}`);
    await sleep(250);
  }
}

const made = [];
const city = psql("select is_open || ',' || weekly_matching_open from public.cities where code = 'blr'");
const app = await serveApp();
const browser = await chromium.launch();
let page;
try {
  const reviewer = await createReviewer();
  made.push(reviewer.id);
  const asha = await createMember({ name: "Asha", gender: "woman", state: "interview_done" });
  const ravi = await createMember({ name: "Ravi", gender: "man", state: "active" });
  made.push(asha.id, ravi.id);

  // ---- Asha builds her profile in the app -------------------------------
  page = await openApp(browser, app, asha);
  const hers = page;
  await see(hers, "Show them who you are.");
  check("interview done opens the profile builder", hers.url().endsWith("/onboarding/profile"), hers.url());
  await shot(hers, "01-builder-empty");

  for (let i = 0; i < 3; i++) {
    const jpeg = await picture(hers, 20 + i * 110, { width: 1500, height: 1700 });
    await press(hers, "Add a photo");
    const chooser = hers.waitForEvent("filechooser");
    await press(hers, "Choose from library");
    await (await chooser).setFiles({ name: `picture-${i}.jpg`, mimeType: "image/jpeg", buffer: jpeg });
    await see(hers, "Use photo");
    if (i === 0) await shot(hers, "02-crop");
    await press(hers, "Use photo");
    await until(`photo ${i + 1} on the server`, () =>
      psql(`select count(*) from public.photos where user_id = '${asha.id}'`) === String(i + 1));
  }
  const sizes = psql(`select string_agg(width || 'x' || height, ',') from public.photos where user_id = '${asha.id}'`);
  const stored = psql(`select string_agg(metadata->>'mimetype', ',') from storage.objects
                       where bucket_id = 'photos' and name like '${asha.id}/checked/%'`);
  check("three photos were cropped, re-encoded and uploaded",
    stored === "image/jpeg,image/jpeg,image/jpeg", { sizes, stored });

  const answers = [
    "A long walk in Cubbon Park, then filter coffee.",
    "I keep a list of the city's best dosas.",
    "Someone who reads the last page first.",
  ];
  for (let i = 0; i < 3; i++) {
    await press(hers, `Prompt ${i + 1}`);
    await press(hers, "Choose a prompt");
    await see(hers, "Search prompts");
    const question = psql(`select question from public.prompts where is_active order by sort, id offset ${i} limit 1`);
    await said(hers, question).click();
    const field = hers.locator("textarea, input[type=text]").last();
    await field.click();
    await field.pressSequentially(answers[i], { delay: 5 });
    await sleep(300);
    if (i === 0) await shot(hers, "03-prompt");
    await press(hers, "Save", { exact: true });
    await until(`prompt ${i + 1} saved`, () =>
      psql(`select count(*) from public.profile_prompts where user_id = '${asha.id}'`) === String(i + 1));
    await see(hers, "Show them who you are.");
  }
  await shot(hers, "04-builder-full");

  await press(hers, "Preview");
  await see(hers, "This is how others will see you.");
  await shot(hers, "05-preview");
  await press(hers, "Back");
  await press(hers, "Send for review");
  await see(hers, "Thank you, Asha.");
  check("submitting waits for review", hers.url().endsWith("/onboarding/review"), hers.url());
  await shot(hers, "06-in-review");

  // ---- A reviewer approves ----------------------------------------------
  await rpc(reviewer, "admin_review_profile", { user_id: asha.id, decision: "approve" });
  if (await said(hers, "Check again").count()) await press(hers, "Check again");
  await until("Asha's introductions", () => hers.url().endsWith("/intros"));
  await see(hers, "Your first introductions");
  check("approval opens introductions, with the first wait", true);
  await shot(hers, "07-first-wait");

  // ---- Ravi's profile, made on the server side ---------------------------
  for (let position = 0; position < 3; position++) {
    const photo = randomUUID();
    const path = `${ravi.id}/checked/${photo}.jpg`;
    const sent = await call(`/storage/v1/object/photos/${path}`, {
      raw: await picture(hers, 210 + position * 60),
      headers: { "content-type": "image/jpeg", apikey: env.SECRET_KEY, authorization: `Bearer ${env.SECRET_KEY}` },
    });
    if (sent.status !== 200) throw new Error(JSON.stringify(sent.body));
    psql(`insert into public.photos (id, user_id, storage_path, position, width, height, has_face, moderation)
          values ('${photo}', '${ravi.id}', '${path}', ${position}, 1080, 1350, true, 'approved')`);
  }
  psql(`insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
        select '${ravi.id}', id, 'Sunday sambar, cooked slowly and shared widely.', row_number() over (order by sort, id) - 1, 'approved'
        from public.prompts where is_active order by sort, id limit 3`);

  // ---- The introduction --------------------------------------------------
  const intro = await rpc(reviewer, "admin_create_intro", {
    a_id: asha.id,
    b_id: ravi.id,
    note_for_a: "You both like slow Sunday mornings.",
    note_for_b: "You both know where the good coffee is.",
  });
  await see(hers, "You both like slow Sunday mornings.");
  check("the introduction arrives on the open screen", true);
  await shot(hers, "08-story");

  await press(hers, "See Ravi's profile");
  await see(hers, "Why you two");
  await until("the profile route", () => hers.url().endsWith(`/intros/${intro.intro_id}`));
  await shot(hers, "09-full-profile");

  await press(hers, "Yes to Ravi");
  await see(hers, "Say yes to Ravi");
  const note = hers.locator("textarea, input[type=text]").last();
  await note.click();
  await note.pressSequentially("Sambar on Sunday? I'm listening.", { delay: 5 });
  await sleep(300);
  await shot(hers, "10-yes-sheet");
  await press(hers, "Send yes");
  await until("her yes", () =>
    psql(`select count(*) from public.intro_responses where intro_id = '${intro.intro_id}'`) === "1");
  await see(hers, "You said yes. We'll tell you if it's mutual.");
  check("her yes waits for his", true);
  await shot(hers, "11-waiting");

  // ---- Ravi opens the push's link -----------------------------------------
  const his = await openApp(browser, app, ravi, `/intros/${intro.intro_id}`, { colorScheme: "dark" });
  page = his;
  await see(his, "You both know where the good coffee is.");
  check("a deep link opens the introduction", his.url().endsWith(`/intros/${intro.intro_id}`), his.url());
  await see(his, "Asha said yes");
  await see(his, "Sambar on Sunday? I'm listening.");
  await shot(his, "12-his-profile-view-dark");
  await press(his, "Yes to Asha");
  await see(his, "Say yes to Asha");
  await press(his, "Send yes");
  await until("the booking screen", () => his.url().endsWith(`/dates/book/${intro.intro_id}`));
  const status = psql(`select status from public.introductions where id = '${intro.intro_id}'`);
  check("two yeses are mutual, with a date to book", status === "mutual"
    && psql(`select count(*) from public.dates where intro_id = '${intro.intro_id}'`) === "1", status);
  await shot(his, "13-his-book-dark");

  page = hers;
  await see(hers, "It's mutual.");
  check("her open screen hears of it", true);
  await shot(hers, "14-her-mutual");

  // ---- Offline -------------------------------------------------------------
  const api = `${env.API_URL}/**`;
  await hers.context().route(api, (route) => route.abort("internetdisconnected"));
  await hers.reload();
  await hers.locator("flt-semantics").first().waitFor({ state: "attached" });
  await see(hers, "It's mutual.");
  // A browser keeps no pictures between loads, so only the words are expected
  // here; on a phone the saved file is shown (test/features/intros).
  check("reopened with the server out of reach, the introduction is still there", true);
  await shot(hers, "15-offline");

  // Smallest phone in the dark, an unfolded one, and on its side.
  await hers.context().unroute(api);
  for (const [name, width, height, colorScheme] of [
    ["16-small-dark", 320, 568, "dark"],
    ["17-folded", 673, 841, "light"],
    ["18-landscape", 844, 390, "light"],
  ]) {
    await hers.setViewportSize({ width, height });
    await hers.emulateMedia({ colorScheme });
    await hers.reload();
    await see(hers, "It's mutual.");
    await shot(hers, name);
  }
} catch (error) {
  check("the run finished", false, String(error));
  if (page) {
    console.error(`at ${page.url()}\n${await screenText(page)}\n${page.problems.join("\n")}`);
    if (shots) await page.screenshot({ path: `${shots}/failed.png` });
  }
} finally {
  await browser.close();
  app.close();
  if (made.length) {
    const ids = made.map((id) => `'${id}'`).join(",");
    psql(`set storage.allow_delete_query = 'true';
          delete from storage.objects where split_part(name, '/', 1) in (${ids});
          delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
          delete from auth.users where id in (${ids});`);
  }
  const [open, matching] = city.split(",");
  psql(`update public.cities set is_open = ${open}, weekly_matching_open = ${matching} where code = 'blr'`);
}
finish();
