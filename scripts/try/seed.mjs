// Sample people and what they are doing, made through the same calls the apps
// use, on the trial's own local database. Run by scripts/try/run.mjs.
//
// TRY_PHOTOS=<folder> puts your own portraits on the profiles: woman-01.jpg,
// man-01.jpg and so on (jpg, png or webp). Without it they are drawn faces.
import { execFile } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import sharp from "sharp";
import { client, localToken, psql, received, stackEnv } from "../e2e/lib.mjs";

export const STAFF = { owner: "owner@trial.test", reviewer: "reviewer@trial.test" };
export const HOST_EMAIL = "cafe@trial.test";

/** In the order the numbers are made: a woman, then a man, and so on. */
const PEOPLE = [
  ["Ananya", 27, "Product designer", "Indiranagar",
    ["Filter coffee, then a long walk in Cubbon Park.", "Remembering birthdays without a calendar.", "The first rain on a warm evening."]],
  ["Arjun", 29, "Software engineer", "Indiranagar",
    ["A slow dosa breakfast and a second-hand book.", "Fixing things that weren't broken.", "A bug that solves itself overnight."]],
  ["Meera", 29, "Paediatrician", "Koramangala",
    ["Sleeping in, then cooking something that takes hours.", "Calm when everyone else isn't.", "A patient's drawing on my desk."]],
  ["Karan", 31, "Chef", "Koramangala",
    ["The vegetable market at seven, then feeding friends.", "Never following my own recipes.", "Someone asking for seconds."]],
  ["Divya", 26, "Architect", "Jayanagar",
    ["Sketching old houses in Basavanagudi.", "Noticing doors and windows nobody else does.", "Finding a quiet table by a window."]],
  ["Rohan", 28, "Photographer", "Jayanagar",
    ["Out before sunrise, asleep by noon.", "Waiting ten minutes for the right light.", "A stranger liking their own portrait."]],
  ["Priya", 31, "Journalist", "HSR Layout",
    ["Three newspapers and too much chai.", "Asking one question too many.", "A source who calls back."]],
  ["Vikram", 33, "Runs a small studio", "HSR Layout",
    ["A long run, then a longer breakfast.", "Turning up early.", "An empty inbox, once."]],
  ["Nisha", 28, "Data analyst", "Whitefield",
    ["Board games that run past midnight.", "Winning quietly.", "A chart that finally makes sense."]],
  ["Aditya", 27, "Doctor", "Frazer Town",
    ["Biryani, a nap and a phone on silent.", "Bad puns at good moments.", "Finishing a shift on time."]],
  ["Sana", 30, "School teacher", "Malleshwaram",
    ["Flower market, temple tank, filter coffee.", "Making anyone read a book.", "A shy child raising a hand."]],
  ["Imran", 30, "Music teacher", "Banashankari",
    ["Practising badly and happily.", "Humming while I think.", "A student who keeps coming back."]],
];

const CAFES = [
  ["Filter House", "12 80 Feet Road, Indiranagar", "Indiranagar", "Two coffees and a slice of cake"],
  ["The Reading Room", "5th Block, Koramangala", "Koramangala", "Two teas and a plate of pakoras"],
  ["Jasmine Courtyard", "11th Main, Jayanagar", "Jayanagar", "Two fresh limes and a dessert to share"],
];

const HOSTS = [
  {
    club: "Filter House", kind: "cafe", email: HOST_EMAIL, cafe: "Filter House",
    title: "Sunday run and coffee", about: "Five easy kilometres, then coffee.",
    days: 5, capacity: 12, going: ["Ananya", "Arjun"], hue: "#2d6a8f",
  },
  {
    club: "Dice and Chai", kind: "community", email: "games@trial.test", cafe: "The Reading Room",
    title: "Board games evening", about: "Six tables, friendly rules, plenty of chai.",
    days: 6, capacity: 24, going: ["Meera", "Karan", "Nisha"], hue: "#7a4f8c",
  },
  {
    club: "Clay Corner", kind: "event_host", email: "clay@trial.test", cafe: "Jasmine Courtyard",
    title: "Pottery for beginners", about: "Make one bowl, badly, in good company.",
    days: 9, capacity: 8, going: ["Divya", "Rohan", "Priya"], hue: "#b4552d",
  },
];

export async function seed(origin) {
  const env = stackEnv();
  const call = client(env);
  const secret = { apikey: env.SECRET_KEY, authorization: `Bearer ${env.SECRET_KEY}` };
  const quote = (text) => `'${String(text).replaceAll("'", "''")}'`;

  const must = (answer, what) => {
    if (answer.status >= 300) throw new Error(`${what}: ${JSON.stringify(answer.body)}`);
    return answer.body;
  };
  const rpc = async (who, name, args = {}) =>
    must(await call(`/rest/v1/rpc/${name}`, { token: who.token, body: args }), name);
  const account = async (user) =>
    must(await call("/auth/v1/admin/users", { body: user, headers: secret }), "account").id;
  /** Nice to have: a sample that can't be made is said, not fatal. */
  const extra = async (what, make) => {
    try {
      await make();
    } catch (error) {
      console.log(`(skipped ${what}: ${error.message.slice(0, 160)})`);
    }
  };

  // The city is open, and the pages that name the business have something to say.
  psql(`update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';
    update public.app_config set value = to_jsonb(${quote(origin)}::text) where key in ('site_url', 'api_url');
    update public.app_config set value = '"help@trial.test"' where key = 'support_email';
    update public.app_config set value = '{"name":"Trial","email":"privacy@trial.test"}' where key = 'privacy_contact';
    update public.app_config set value = '{"name":"Trial","email":"grievance@trial.test"}' where key = 'grievance_officer';`);

  // ------------------------------------------------------------------ members
  // Complete members, as `mila seed-test` makes them, then given their own lives.
  const { stdout } = await promisify(execFile)(
    process.execPath,
    [fileURLToPath(new URL("../../deploy/seed-test/members.mjs", import.meta.url))],
    {
      env: {
        ...process.env,
        SEED_API_URL: env.API_URL,
        SEED_SERVICE_KEY: env.SERVICE_ROLE_KEY,
        SEED_CITY: "blr",
        SEED_COUNT: String(PEOPLE.length),
        SEED_FIRST: "2",
        // Ordinary members, not test accounts, so that the admin pages count them.
        // Nothing is ever sent to these numbers here.
        SEED_PREFIX: "+9199",
      },
    },
  );
  const area = (name) =>
    psql(`select id from public.areas where city_code = 'blr' and name = ${quote(name)}`);
  const members = JSON.parse(stdout.trim().split("\n").at(-1)).map((made, i) => {
    const [name, age, job, home, answers] = PEOPLE[i];
    const id = psql(`select id from auth.users where phone = ${quote(made.phone.slice(1))}`);
    psql(`update public.profiles set first_name = ${quote(name)}, job_title = ${quote(job)},
        birth_date = (current_date - interval '${age} years' - interval '40 days')::date,
        area_id = '${area(home)}' where id = '${id}';
      ${answers.map((answer, position) => `update public.profile_prompts set answer = ${quote(answer)}
        where user_id = '${id}' and position = ${position};`).join("\n")}`);
    return { ...made, name, id, token: localToken(env, id) };
  });
  const who = Object.fromEntries(members.map((m) => [m.name, m]));
  await ownPhotos(env, secret, members);

  // -------------------------------------------------------------------- staff
  const staff = {};
  for (const [role, email] of Object.entries(STAFF)) {
    const password = `Pw-${randomBytes(12).toString("hex")}`;
    const id = await account({ email, password, email_confirm: true });
    psql(`insert into public.staff_roles (user_id, role) values ('${id}', '${role}')`);
    const session = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
    staff[role] = { id, token: must(session, "staff sign-in").access_token };
  }
  const { owner, reviewer } = staff;

  // -------------------------------------------------------------------- cafés
  const cafes = {};
  const tomorrow = () => psql("select (now() at time zone 'Asia/Kolkata')::date + 1");
  for (const [name, address, home, menu] of CAFES) {
    const spot = psql(`select extensions.st_y(centroid::extensions.geometry) || ',' ||
      extensions.st_x(centroid::extensions.geometry) from public.areas where id = '${area(home)}'`);
    const [lat, lng] = spot.split(",").map(Number);
    cafes[name] = (await rpc(owner, "admin_venue_save", {
      venue: {
        name, address, city_code: "blr", area_id: area(home), lat, lng, first_date_menu: menu,
        contact_name: "Manager", contact_email: `${name.toLowerCase().replaceAll(" ", ".")}@trial.test`,
      },
    })).id;
    await rpc(owner, "admin_venue_slots_bulk", {
      venue_id: cafes[name], weekdays: [1, 2, 3, 4, 5, 6, 7], times: ["11:00", "17:00", "19:00"],
      from_date: tomorrow(), weeks: 2, capacity: 3,
    });
  }

  // ------------------------------------------------- introductions, at every stage
  const introduce = async (a, b, noteA, noteB) =>
    (await rpc(reviewer, "admin_create_intro", {
      a_id: who[a].id, b_id: who[b].id, note_for_a: noteA, note_for_b: noteB,
    })).intro_id;
  const answer = (name, intro, note) =>
    rpc(who[name], "respond_to_intro", { intro_id: intro, kind: "yes", ...(note ? { note } : {}) });
  const firstSlot = async (name, date, cafe) => {
    const open = (await rpc(who[name], "get_date_options", { date_id: date })).options
      .filter((option) => option.available);
    return (open.find((option) => option.venue.name === cafe) ?? open[0]).slot_id;
  };
  const bothBook = async (a, b, date) => {
    const slot = await firstSlot(a, date, "Filter House");
    await rpc(who[a], "book_date", { date_id: date, slot_id: slot });
    return { booked: await rpc(who[b], "book_date", { date_id: date, slot_id: slot }) };
  };

  // Booked, and chatting.
  const one = await introduce("Ananya", "Arjun", "You both like long walks.", "You both love a slow breakfast.");
  await answer("Arjun", one, "Dosa first, walk after?");
  const oneDate = (await answer("Ananya", one)).date_id;
  const { booked } = await bothBook("Ananya", "Arjun", oneDate);
  for (const [name, body] of [
    ["Arjun", "Table by the window?"],
    ["Ananya", "Yes. I'll be the one with the sketchbook."],
    ["Arjun", "Then I'll bring the bad jokes."],
    ["Ananya", "Deal. See you there."],
  ]) {
    await rpc(who[name], "send_message", {
      id: randomUUID(), conversation_id: booked.date.conversation_id, body,
    });
  }

  // Already met once, and both would meet again. Its time is moved into the past.
  await extra("the finished date", async () => {
    const met = await introduce("Nisha", "Aditya", "You both like games.", "You both work with puzzles.");
    await answer("Aditya", met);
    const date = (await answer("Nisha", met)).date_id;
    await bothBook("Nisha", "Aditya", date);
    const slot = psql(`insert into public.venue_slots (venue_id, starts_at, capacity)
      values ('${cafes["Jasmine Courtyard"]}', now() - interval '2 hours', 2) returning id`).split("\n")[0];
    psql(`update public.dates set slot_id = '${slot}' where id = '${date}'`);
    // Both said all was well, or it would be a missed check-in for your team.
    for (const name of ["Nisha", "Aditya"]) {
      await rpc(who[name], "checkin", { date_id: date, answer: "all_good" });
    }
    psql(`update public.venue_slots set starts_at = now() - interval '1 day' where id = '${slot}'`);
    for (const name of ["Nisha", "Aditya"]) {
      await rpc(who[name], "submit_feedback", {
        date_id: date, other_showed_up: true, meet_again: "yes", matched_profile: "yes", felt_safe: true,
      });
    }
  });

  // One has picked a time; the other has to confirm it.
  const two = await introduce("Divya", "Rohan", "You both notice small things.", "You both like early light.");
  await answer("Rohan", two);
  const twoDate = (await answer("Divya", two)).date_id;
  await rpc(who.Divya, "book_date", { date_id: twoDate, slot_id: await firstSlot("Divya", twoDate) });

  // One said yes and is waiting; one hasn't been answered at all.
  const three = await introduce("Priya", "Vikram", "You both get up early.", "You both ask good questions.");
  await answer("Priya", three, "Breakfast after your run?");
  const four = await introduce("Meera", "Karan", "You both like feeding people.", "You both stay calm in a rush.");

  // ------------------------------------------------------------------- events
  const at = (days, hour) => {
    const when = new Date(Date.now() + days * 86_400_000);
    when.setUTCHours(hour, 30, 0, 0);
    return when.toISOString();
  };
  for (const host of HOSTS) {
    await extra(`the event "${host.title}"`, async () => {
      const partner = (await rpc(owner, "admin_partner_save", {
        partner: { name: host.club, kind: host.kind, city_code: "blr", contact_email: host.email },
      })).id;
      await rpc(owner, "admin_partner_vet", {
        partner_id: partner,
        checklist: {
          video_call: true, two_references: true, venue_permission: true, code_of_conduct: true,
          note: "Sample host",
        },
      });
      if (host.kind === "cafe") {
        psql(`update public.venues set partner_id = '${partner}' where id = '${cafes[host.cafe]}'`);
      }
      const signedIn = await invite(call, owner, partner, host.email);
      const form = {
        title: host.title, description: host.about, starts_at: at(host.days, 4), ends_at: at(host.days, 6),
        venue_id: cafes[host.cafe], capacity: host.capacity, price_paise: 0,
      };
      const event = (await rpc(signedIn, "partner_event_save", { event: form, submit: false })).event_id;
      await rpc(signedIn, "partner_event_save", { event: { event_id: event }, submit: true });
      await rpc(reviewer, "admin_event_decide", { event_id: event, decision: "approve" });
      for (const name of host.going) {
        await rpc(who[name], "rsvp_event", { event_id: event, going: true });
      }
    });
  }

  // ------------------------------------------------ things for your team to do
  await extra("the profile to review", async () => {
    psql(`update public.profiles set onboarding_state = 'profile_submitted', is_reviewed = false,
      profile_submitted_at = now() where id = '${who.Sana.id}'`);
  });
  await extra("the safety report", () =>
    rpc(who.Meera, "report_user", {
      reported_id: who.Karan.id, context_type: "intro", context_id: four, category: "other",
      details: "Sample report: the job on the profile doesn't seem right.", also_block: false,
    }));
  await extra("the waiting list", async () => {
    for (const [i, gender] of ["woman", "man", "man"].entries()) {
      const id = await account({ phone: `+9199000000${50 + i}`, phone_confirm: true });
      psql(`insert into public.consents (user_id, purpose, notice_version, granted)
        values ('${id}', 'core_service', public.cfg('consent_notice_version') #>> '{}', true)`);
      await rpc({ token: localToken(env, id) }, "join_waitlist", { city_code: "pnq", gender });
    }
  });
  await extra("the support message", () =>
    rpc(who.Divya, "contact_support", {
      topic: "help", message: "Sample message: can I change the area I want to meet in?",
    }));

  return {
    logins: [
      [who.Ananya, "a booked date with Arjun, and the chat"],
      [who.Arjun, "the other side of that chat"],
      [who.Meera, "an introduction waiting for an answer"],
      [who.Rohan, "Divya picked a time: confirm it"],
      [who.Priya, "said yes, waiting for Vikram"],
      [who.Nisha, "a date that happened, both said yes"],
      [who.Imran, "nothing this week yet: the waiting screen"],
    ].map(([member, shows]) => ({ name: member.name, phone: member.phone, shows })),
  };
}

/** Invites a café or host as your team would, and signs them in. */
async function invite(call, owner, partner, email) {
  const invited = await call("/functions/v1/admin-invite-user", {
    token: owner.token,
    body: { email, kind: "partner", partner_id: partner },
  });
  if (invited.status >= 300) throw new Error(`invite: ${JSON.stringify(invited.body)}`);
  const mail = invited.body.link
    ? null
    : (await received("email")).findLast((m) => m.to.includes(email));
  const link = invited.body.link ?? mail?.text.match(/http\S+token_hash=\S+/)?.[0];
  const opened = await call("/functions/v1/auth-verify", {
    body: { type: "magiclink", token_hash: new URL(link).searchParams.get("token_hash") },
  });
  if (!opened.body?.access_token) throw new Error(`host sign-in: ${JSON.stringify(opened.body)}`);
  return { token: opened.body.access_token };
}

/** The portraits in TRY_PHOTOS, over the drawn ones. */
async function ownPhotos(env, secret, members) {
  const folder = process.env.TRY_PHOTOS;
  if (!folder) return;
  if (!existsSync(folder)) throw new Error(`TRY_PHOTOS: there is no folder ${folder}`);
  const files = readdirSync(folder).filter((f) => /\.(jpe?g|png|webp)$/i.test(f)).sort();
  const of = { woman: files.filter((f) => /^woman/i.test(f)), man: files.filter((f) => /^man/i.test(f)) };
  let used = 0;
  for (const member of members) {
    const file = of[member.gender].shift();
    if (!file) continue;
    // Upright, three ways: whole, closer, and mirrored.
    const whole = await sharp(readFileSync(join(folder, file))).rotate()
      .resize(720, 960, { fit: "cover", position: "attention" }).jpeg({ quality: 86 }).toBuffer();
    const shots = [
      whole,
      await sharp(whole).extract({ left: 90, top: 60, width: 540, height: 720 }).resize(720, 960)
        .jpeg({ quality: 86 }).toBuffer(),
      await sharp(whole).flop().jpeg({ quality: 86 }).toBuffer(),
    ];
    const paths = psql(`select string_agg(storage_path, ',' order by position) from public.photos
      where user_id = '${member.id}'`).split(",");
    for (const [i, path] of paths.entries()) {
      const stored = await fetch(`${env.API_URL}/storage/v1/object/photos/${path}`, {
        method: "POST",
        headers: { ...secret, "content-type": "image/jpeg", "x-upsert": "true" },
        body: shots[i] ?? whole,
      });
      if (!stored.ok) throw new Error(`photo ${file}: ${await stored.text()}`);
    }
    used++;
  }
  console.log(`Put ${used} of your photos on the profiles.`);
}
