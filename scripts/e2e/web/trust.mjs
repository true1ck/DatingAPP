// A later selfie beside the photos and the banned faces, asking a member to
// verify again, and the review time, through a browser. Run with the local stack
// and the web app up: npm run e2e:web
// SHOTS=<folder> also saves screenshots at 360, 768 and 1280 wide.
import { randomUUID } from "node:crypto";
import { chromium } from "playwright";
import { until } from "../lib.mjs";
import {
  check,
  cleanUp,
  createStaff,
  env,
  finish,
  look,
  member,
  psql,
  signInWithLink,
  storePhoto,
  TINY_JPEG,
  watchPolicy,
  web,
} from "./lib.mjs";

const PHONES = ["919800000091", "919800000092"];
const STAFF = ["trust-safety@e2e.test", "trust-reviewer@e2e.test"];
const browser = await chromium.launch();

async function visitor() {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  const page = await context.newPage();
  const blocked = await watchPolicy(page);
  return { page, blocked };
}

const store = (bucket, path) =>
  fetch(`${env.API_URL}/storage/v1/object/${bucket}/${path}`, {
    method: "POST",
    headers: {
      apikey: env.SECRET_KEY,
      authorization: `Bearer ${env.SECRET_KEY}`,
      "content-type": "image/jpeg",
      "x-upsert": "true",
    },
    body: TINY_JPEG,
  });

function clean() {
  psql(`delete from public.banned_faces where image_path like 'e2e-%';`);
  cleanUp(PHONES);
  psql(`delete from auth.users where email in (${STAFF.map((e) => `'${e}'`).join(",")});`);
}

/** Every picture on the page has really loaded. */
const loaded = (page) =>
  until(
    () =>
      page.evaluate(() =>
        [...document.images].length > 0 &&
        [...document.images].every((i) => i.complete && i.naturalWidth > 0)
      ),
    15,
  );

const mfa = psql("select value from public.app_config where key = 'staff_mfa_required'");
try {
  clean();
  psql("update public.app_config set value = 'false' where key = 'staff_mfa_required'");
  await createStaff(STAFF[0], "safety");
  await createStaff(STAFF[1], "reviewer");

  const asked = await member(
    PHONES[0],
    `first_name = 'Meera', gender = 'woman', city_code = 'blr', birth_date = date '1996-01-01',
     onboarding_state = 'active', is_reviewed = true`,
  );
  for (let position = 0; position < 3; position++) await storePhoto(asked, position);
  const checkId = randomUUID();
  psql(`insert into public.selfie_checks (id, user_id, reason, due_by, selfie_at, uploaded_at)
        values ('${checkId}', '${asked}', 'photos', now() + interval '7 days', now(), now())`);
  await store("selfies", `${asked}/${checkId}.jpg`);
  // Someone banned, whose face is kept.
  const gone = randomUUID();
  const kept = `e2e-${gone}.jpg`;
  psql(`insert into public.banned_faces (banned_user_id, gender, birth_year, city_code, image_path)
        values ('${gone}', 'woman', 1995, 'blr', '${kept}')`);
  await store("banned-faces", kept);

  const { page, blocked } = await visitor();
  await signInWithLink(page, STAFF[0]);
  await page.goto(`${web}/admin/verification`);
  const open = page.getByRole("link", { name: "Open the new selfie of Meera" });
  check("the new selfie is listed with why", await open.isVisible() &&
    await page.getByText("Most of the photos are new").first().isVisible());
  await look(page, "selfie-queue");
  await open.click();
  await page.getByRole("heading", { name: "Is this still Meera?" }).waitFor();
  check("the selfie, the photos and the banned face load", await loaded(page),
    await page.evaluate(() => [...document.images].map((i) => [i.src, i.naturalWidth])));
  check("the banned account is there to compare",
    await page.getByText("born 1995").isVisible() &&
      await page.getByText("account erased").isVisible());
  await look(page, "selfie-check");

  await page.getByText("Ask for another").first().click();
  await page.getByLabel("What is wrong (the member reads this)").fill("Your face is in shadow.");
  await page.getByRole("button", { name: "Ask for another" }).click();
  await page.waitForURL((url) => url.searchParams.get("done") === "refused");
  check("refusing says so", await page.getByText("Refused. They are told why").isVisible());
  check("and another is wanted", psql(
    `select refused_note || ':' || (selfie_at is null) from public.selfie_checks
     where id = '${checkId}'`) === "Your face is in shadow.:true");

  await page.goto(`${web}/admin/members/${asked}`);
  check("the member page shows the check",
    await page.getByRole("heading", { name: "Selfies and cancellations" }).isVisible() &&
      await page.getByText("Not sent yet").isVisible());
  await page.getByText("Verify again").click();
  await page.locator("#selfie-note").fill("A photo looks like someone else.");
  await page.getByRole("button", { name: "Ask for a new selfie" }).click();
  await page.waitForURL((url) => url.searchParams.get("done") === "selfie_asked");
  check("staff can ask to verify again",
    psql(`select reason from public.selfie_checks where id = '${checkId}'`) === "staff" &&
      await page.getByText("No new introductions meanwhile.").isVisible());
  await look(page, "member-standing");
  check("nothing on the page was blocked by its policy", blocked.length === 0, blocked);

  const reviewer = await visitor();
  await signInWithLink(reviewer.page, STAFF[1]);
  await reviewer.page.goto(`${web}/admin/review`);
  check("the review queue says how long profiles wait",
    await reviewer.page.getByText(/Median review time|No profile was decided/).isVisible());
  await reviewer.page.goto(`${web}/admin/faces/${randomUUID()}`);
  check("a reviewer is turned away from banned faces",
    !new URL(reviewer.page.url()).pathname.startsWith("/admin/faces"), reviewer.page.url());
} finally {
  psql(`update public.app_config set value = '${mfa}' where key = 'staff_mfa_required'`);
  clean();
  await browser.close();
}
finish();
