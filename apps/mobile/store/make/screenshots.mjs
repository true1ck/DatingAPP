// Takes the store screenshots from the running app: invented members with drawn
// pictures go into the local database, the built web app shows them, and each
// screen is framed with its caption at the exact size a store asks for.
// Local stack only; it removes what it added.
//
//   supabase start, then in apps/mobile:
//     flutter build web --release --no-web-resources-cdn --dart-define=MILA_ENV=prod \
//       --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
//   node apps/mobile/store/make/screenshots.mjs
//
// ONLY=play/phone takes one size. RAW=<folder> keeps the unframed screens.
import { randomUUID } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";
import {
  call,
  createMember,
  createReviewer,
  env,
  openApp,
  psql,
  rpc,
  serveApp,
  sleep,
} from "../../../../scripts/e2e/app/support.mjs";
import { cafe, jpeg, lakePath, PEOPLE, portrait } from "./art.mjs";

const store = new URL("../", import.meta.url);
const captions = JSON.parse(readFileSync(new URL("listing/captions.json", store), "utf8"));

/**
 * Each size a store takes. `screen` is the size the app is laid out at, in
 * logical pixels: a real phone or tablet, so that it shows its own layout.
 */
export const SIZES = {
  "play/phone": { width: 1080, height: 1920, screen: [412, 892] },
  "play/tablet-7": { width: 1224, height: 2176, screen: [600, 960] },
  "play/tablet-10": { width: 1620, height: 2880, screen: [800, 1280] },
  "apple/iphone-6.9": { width: 1320, height: 2868, screen: [440, 956] },
  "apple/iphone-6.3": { width: 1206, height: 2622, screen: [402, 874] },
  "apple/ipad-13": { width: 2064, height: 2752, screen: [1032, 1376] },
  "apple/iphone-duo-outer": { width: 1398, height: 2034, screen: [466, 678] },
  "apple/iphone-duo-inner": { width: 2007, height: 2853, screen: [669, 951] },
};

/** Where the caption ends and how big the app's screen is drawn under it. */
function layout({ width, height, screen: [w, h] }) {
  const margin = Math.round(width * 0.055);
  const top = Math.round(height * 0.145);
  const scale = Math.min((width - 2 * margin) / w, (height - top - margin) / h);
  return { margin, top, scale, drawn: [Math.round(w * scale), Math.round(h * scale)] };
}

const secret = () => ({ apikey: env.SECRET_KEY, authorization: `Bearer ${env.SECRET_KEY}` });

async function upload(bucket, path, bytes, headers = secret()) {
  const sent = await call(`/storage/v1/object/${bucket}/${path}`, {
    raw: bytes,
    headers: { "content-type": "image/jpeg", ...headers },
  });
  if (sent.status !== 200) throw new Error(`upload ${bucket}/${path}: ${JSON.stringify(sent.body)}`);
}

const made = { users: [], venues: [], partners: [], events: [] };
const quote = (text) => `'${text.replaceAll("'", "''")}'`;

async function staff(role) {
  const user = await createReviewer();
  psql(`update public.staff_roles set role = '${role}' where user_id = '${user.id}'`);
  made.users.push(user.id);
  return user;
}

async function member(studio, key, details) {
  const person = PEOPLE[key];
  const user = await createMember({ name: person.name, gender: person.gender, state: "active" });
  made.users.push(user.id);
  psql(`update public.profiles set
      area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
      birth_date = ${quote(details.born)}, job_title = ${quote(details.job)}, education = ${quote(details.education)},
      height_cm = ${details.height}, languages = array[${details.languages.map(quote).join(",")}],
      diet = 'veg', smoking = 'never', drinking = 'sometimes', intent = 'serious'
    where id = '${user.id}'`);
  for (let position = 0; position < 3; position++) {
    const id = randomUUID();
    const path = `${user.id}/checked/${id}.jpg`;
    await upload("photos", path, await jpeg(studio, portrait(person, position)));
    psql(`insert into public.photos (id, user_id, storage_path, position, width, height, has_face, matches_selfie, moderation)
      values ('${id}', '${user.id}', '${path}', ${position}, 1080, 1350, true, true, 'approved')`);
  }
  details.prompts.forEach(([prompt, answer], position) => {
    psql(`insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
      values ('${user.id}', ${quote(prompt)}, ${quote(answer)}, ${position}, 'approved')`);
  });
  return user;
}

async function venue(studio, owner, name, address, menu) {
  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  const { id } = await rpc(owner, "admin_venue_save", {
    venue: {
      name, address, city_code: "blr", area_id: area, lat: 12.9719, lng: 77.6412,
      first_date_menu: menu, is_test: true,
    },
  });
  made.venues.push(id);
  const path = `${id}/${randomUUID()}.jpg`;
  await upload("venue-assets", path, await jpeg(studio, cafe()), {
    authorization: `Bearer ${owner.session.access_token}`,
  });
  await rpc(owner, "admin_venue_save", { venue: { id, photo_path: path } });
  await rpc(owner, "admin_venue_slots_bulk", {
    venue_id: id,
    weekdays: [1, 2, 3, 4, 5, 6, 7],
    times: ["11:00", "18:30"],
    from_date: psql("select (now() at time zone 'Asia/Kolkata')::date + 2"),
    weeks: 1,
    capacity: 2,
  });
  return id;
}

async function events(studio, venueId) {
  const host = (name, kind) => {
    const id = psql(`insert into public.partners (name, kind, city_code, contact_email, vetted_at, vetting)
      values (${quote(name)}, '${kind}', 'blr', 'host@example.test', now(),
        '{"video_call": true, "two_references": true, "venue_permission": true, "code_of_conduct": true}')
      returning id`).split("\n")[0];
    made.partners.push(id);
    return id;
  };
  const runners = host("Lakeside Run Club", "run_club");
  const collective = host("Courtyard Collective", "run_club");
  const event = (partner, title, days, hour, description, price) => {
    const id = psql(`insert into public.events (partner_id, city_code, venue_id, title, description, starts_at, ends_at,
        capacity, age_min, age_max, price_paise, approved_at, is_test)
      select '${partner}', 'blr', '${venueId}', ${quote(title)}, ${quote(description)}, t, t + interval '2 hours',
        20, 23, 40, ${price}, now(), true
      from (select (((now() at time zone 'Asia/Kolkata')::date + ${days}) + time '${hour}') at time zone 'Asia/Kolkata' as t) s
      returning id`).split("\n")[0];
    made.events.push(id);
    return id;
  };
  const run = event(runners, "Sunday lake run and coffee", 5, "07:00", "Five easy kilometres, then filter coffee. All paces.", 0);
  const games = event(collective, "Board games evening", 9, "18:00", "Bring yourself. Games and snacks on the table.", 30000);
  const books = event(collective, "Book swap on the terrace", 16, "17:00", "Bring a book you loved and leave with another.", 0);
  for (const [id, picture] of [[run, lakePath()], [games, cafe()], [books, cafe()]]) {
    await upload("event-assets", `${id}/cover.jpg`, await jpeg(studio, picture));
    psql(`update public.events set image_path = '${id}/cover.jpg' where id = '${id}'`);
  }
  return run;
}

function cleanUp(city) {
  const list = (ids) => ids.map(quote).join(",") || "null";
  const users = list(made.users);
  psql(`set storage.allow_delete_query = 'true';
    delete from storage.objects where split_part(name, '/', 1) in (${list([...made.users, ...made.venues, ...made.events])});
    delete from public.events where id::text in (${list(made.events)});
    delete from public.partners where id::text in (${list(made.partners)});
    delete from public.moderation_queue where user_id::text in (${users});
    delete from public.introductions where a_id::text in (${users}) or b_id::text in (${users});
    delete from public.venues where id::text in (${list(made.venues)});
    delete from auth.users where id::text in (${users});`);
  const [open, matching] = city.split(",");
  psql(`update public.cities set is_open = ${open}, weekly_matching_open = ${matching} where code = 'blr'`);
}

/** The caption above the app's screen, on the brand's black. */
function frame(size, caption, screen) {
  const { margin, top, scale, drawn } = layout(size);
  const font = readFileSync(
    fileURLToPath(new URL("../../assets/fonts/InstrumentSerif-Regular.ttf", import.meta.url)),
  ).toString("base64");
  const type = Math.round(Math.min(size.width * 0.074, top * 0.34));
  return `<!doctype html><style>
    @font-face { font-family: Caption; src: url(data:font/ttf;base64,${font}); }
    body { margin: 0; width: ${size.width}px; height: ${size.height}px; background: #0a0a0a; overflow: hidden;
      display: flex; flex-direction: column; align-items: center; }
    h1 { height: ${top}px; margin: 0; padding: 0 ${margin}px; display: flex; align-items: center; justify-content: center;
      text-align: center; text-wrap: balance; color: #fff; font: 400 ${type}px/1.08 Caption, serif; }
    img { width: ${drawn[0]}px; height: ${drawn[1]}px; border-radius: ${Math.round(22 * scale)}px;
      box-shadow: 0 0 0 ${Math.max(3, Math.round(scale * 2))}px #2a2a29; }
  </style><h1>${caption}</h1><img src="data:image/png;base64,${screen.toString("base64")}">`;
}

async function settle(page) {
  await page.waitForLoadState("networkidle").catch(() => {});
  // Signed picture links, fonts and the entrance of each screen.
  await sleep(3500);
}

/** Scrolls as a finger does, stopping before it lifts so that nothing flings on. */
async function drag(page, x, from, distance) {
  const touch = await page.context().newCDPSession(page);
  const send = (type, y) =>
    touch.send("Input.dispatchTouchEvent", { type, touchPoints: y === undefined ? [] : [{ x, y }] });
  // The first few pixels of a drag go to telling it apart from a tap.
  for (let left = distance; left > 0; ) {
    const step = Math.min(left + 18, from * 0.8);
    await send("touchStart", from);
    for (let i = 1; i <= 12; i++) await send("touchMove", from - (step * i) / 12);
    await sleep(300);
    await send("touchMove", from - step);
    await send("touchEnd");
    await sleep(300);
    left -= step - 18;
  }
  await touch.detach();
}

async function main() {
  const wanted = Object.entries(SIZES).filter(([name]) => !process.env.ONLY || name === process.env.ONLY);
  if (wanted.length === 0) throw new Error(`no such size: ${process.env.ONLY}`);
  const raw = process.env.RAW;
  const city = psql("select is_open || ',' || weekly_matching_open from public.cities where code = 'blr'");
  const app = await serveApp();
  const browser = await chromium.launch();
  const problems = [];
  try {
    const studio = await browser.newPage();
    const framing = await browser.newPage();
    const owner = await staff("owner");
    const reviewer = await staff("reviewer");
    psql("update public.cities set is_open = true, weekly_matching_open = true where code = 'blr'");

    const meera = await member(studio, "meera", {
      born: "1998-04-12", job: "Product designer", education: "NID", height: 165,
      languages: ["English", "Hindi", "Kannada"],
      prompts: [
        ["sunday_looks_like", "Filter coffee, a long walk, and no plans after noon."],
        ["learning", "Pottery. My bowls are still mostly ashtrays."],
        ["first_date", "Somewhere quiet enough to actually hear each other."],
      ],
    });
    const arjun = await member(studio, "arjun", {
      born: "1996-09-03", job: "Architect", education: "CEPT", height: 178,
      languages: ["English", "Hindi", "Tamil"],
      prompts: [
        ["sunday_looks_like", "A slow cycle round the lake, then dosa that needs a queue."],
        ["small_joy", "Old buildings with their original window frames."],
        ["looking_for", "Someone who asks the second question."],
      ],
    });
    const cafeId = await venue(studio, owner, "Tamarind Yard", "12 Tamarind Lane", "Two filter coffees and a slice of cake");
    await venue(studio, owner, "Jamun House", "4 Jamun Lane", "Two coffees and a plate to share");
    const run = await events(studio, cafeId);

    const intro = (
      await rpc(reviewer, "admin_create_intro", {
        a_id: meera.id,
        b_id: arjun.id,
        note_for_a: "You both start a Sunday with coffee and a long way round.",
        note_for_b: "You both notice how places are made.",
      })
    ).intro_id;
    await rpc(arjun, "respond_to_intro", { intro_id: intro, kind: "yes", note: "Coffee after a walk round the lake?" });

    const shoot = async (names) => {
      for (const [name, size] of wanted) {
        const { scale } = layout(size);
        const [width, height] = size.screen;
        const page = await openApp(browser, app, meera, "/", {
          viewport: { width, height },
          deviceScaleFactor: scale,
          locale: "en-IN",
          timezoneId: "Asia/Kolkata",
          hasTouch: true,
        });
        for (const [shot, path, scrolled = 0, wide = path] of names) {
          // A window with room for two panes shows one thing beside its list.
          await page.goto(`${app.url}${width >= 840 ? wide : path}`);
          await page.locator("flt-semantics").first().waitFor({ state: "attached", timeout: 30_000 });
          await settle(page);
          if (scrolled) {
            // Over the right-hand side, where a two-pane window shows the profile.
            await drag(page, width * 0.75, height * 0.75, height * scrolled);
            await settle(page);
          }
          const screen = await page.screenshot();
          if (raw) {
            mkdirSync(`${raw}/${name}`, { recursive: true });
            writeFileSync(`${raw}/${name}/${shot}.png`, screen);
          }
          await framing.setViewportSize({ width: size.width, height: size.height });
          await framing.setContent(frame(size, captions[shot], screen));
          await framing.evaluate(async () => {
            await document.fonts.ready;
            await Promise.all([...document.images].map((image) => image.decode()));
          });
          const folder = fileURLToPath(new URL(`screenshots/${name}/`, store));
          mkdirSync(folder, { recursive: true });
          await framing.screenshot({ path: `${folder}${shot}.jpg`, type: "jpeg", quality: 86 });
          console.log(`${name}/${shot}`);
        }
        problems.push(...page.problems.map((problem) => `${name}: ${problem}`));
        await page.context().close();
      }
    };

    // Waiting for her answer.
    await shoot([["01-introductions", "/intros"], ["02-profile", `/intros/${intro}`, 0.78]]);

    // Both say yes: there is a time to pick.
    const dateId = (await rpc(meera, "respond_to_intro", { intro_id: intro, kind: "yes" })).date_id;
    await shoot([["03-booking", `/dates/book/${intro}`]]);

    // Booked, and talking.
    const slot = (await rpc(meera, "get_date_options", { date_id: dateId })).options[0].slot_id;
    await rpc(meera, "book_date", { date_id: dateId, slot_id: slot });
    await rpc(arjun, "book_date", { date_id: dateId, slot_id: slot });
    const conversation = psql(`select id from public.conversations where date_id = '${dateId}'`);
    for (const [from, body] of [
      [arjun, "Booked! I'll be the one with round glasses."],
      [meera, "Good, I'll find you by the window."],
      [arjun, "Strong filter coffee or something gentler?"],
      [meera, "Strong, no sugar. And you?"],
      [arjun, "Same. I'll order when I get there."],
      [meera, "Perfect. See you Sunday."],
    ]) {
      await rpc(from, "send_message", { id: randomUUID(), conversation_id: conversation, body });
    }
    await shoot([
      ["04-date", `/dates/${dateId}`],
      ["05-chat", `/dates/${dateId}/chat`],
      ["06-events", "/events", 0, `/events/${run}`],
    ]);
  } finally {
    await browser.close();
    app.close();
    cleanUp(city);
  }
  if (problems.length) console.warn(`The app reported:\n${[...new Set(problems)].join("\n")}`);
}

await main();
