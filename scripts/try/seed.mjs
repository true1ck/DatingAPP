// Sample people and what they are doing, made through the same calls the apps
// use, on the trial's own local database. Run by scripts/try/run.mjs.
import { execFile } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { client, localToken, psql, received, stackEnv } from "../e2e/lib.mjs";

export const STAFF = { owner: "owner@trial.test", reviewer: "reviewer@trial.test" };
export const HOST_EMAIL = "cafe@trial.test";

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

  // The city is open, and the pages that name the business have something to say.
  psql(`update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';
    update public.app_config set value = to_jsonb(${quote(origin)}::text) where key in ('site_url', 'api_url');
    update public.app_config set value = '"help@trial.test"' where key = 'support_email';
    update public.app_config set value = '{"name":"Trial","email":"privacy@trial.test"}' where key = 'privacy_contact';
    update public.app_config set value = '{"name":"Trial","email":"grievance@trial.test"}' where key = 'grievance_officer';`);

  // Complete members with drawn portraits, as `mila seed-test` makes them.
  const { stdout } = await promisify(execFile)(
    process.execPath,
    [fileURLToPath(new URL("../../deploy/seed-test/members.mjs", import.meta.url))],
    {
      env: {
        ...process.env,
        SEED_API_URL: env.API_URL,
        SEED_SERVICE_KEY: env.SERVICE_ROLE_KEY,
        SEED_CITY: "blr",
        SEED_COUNT: "7",
        SEED_FIRST: "2",
      },
    },
  );
  const members = JSON.parse(stdout.trim().split("\n").at(-1)).map((made) => {
    const id = psql(`select id from auth.users where phone = ${quote(made.phone.slice(1))}`);
    return { ...made, id, token: localToken(env, id) };
  });
  const [divya, bala, meera, chetan, , , priya] = members;
  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  psql(`update public.profiles set area_id = '${area}'
    where id in (${members.map((m) => quote(m.id)).join(",")})`);

  // Staff.
  const staff = {};
  for (const [role, email] of Object.entries(STAFF)) {
    const password = `Pw-${randomBytes(12).toString("hex")}`;
    const id = await account({ email, password, email_confirm: true });
    psql(`insert into public.staff_roles (user_id, role) values ('${id}', '${role}')`);
    const session = await call("/auth/v1/token?grant_type=password", { body: { email, password } });
    staff[role] = { id, token: must(session, "staff sign-in").access_token };
  }
  const { owner, reviewer } = staff;

  // A café with times to book.
  const venue = (await rpc(owner, "admin_venue_save", {
    venue: {
      name: "Filter House", address: "12 80 Feet Road, Indiranagar", city_code: "blr",
      area_id: area, lat: 12.9719, lng: 77.6412, first_date_menu: "Two coffees and a slice",
    },
  })).id;
  psql(`update public.venues set is_test = true where id = '${venue}'`);
  await rpc(owner, "admin_venue_slots_bulk", {
    venue_id: venue, weekdays: [1, 2, 3, 4, 5, 6, 7], times: ["11:00", "17:00", "19:00"],
    from_date: psql("select (now() at time zone 'Asia/Kolkata')::date + 2"), weeks: 2, capacity: 3,
  });

  // Divya and Bala: both said yes, a table is booked, and they are chatting.
  const introduce = async (a, b, noteA, noteB) =>
    (await rpc(reviewer, "admin_create_intro", {
      a_id: a.id, b_id: b.id, note_for_a: noteA, note_for_b: noteB,
    })).intro_id;
  const first = await introduce(divya, bala, "You both like long walks.", "You both cook on Sundays.");
  await rpc(bala, "respond_to_intro", { intro_id: first, kind: "yes" });
  const dateId = (await rpc(divya, "respond_to_intro", { intro_id: first, kind: "yes" })).date_id;
  const slot = (await rpc(divya, "get_date_options", { date_id: dateId })).options
    .find((option) => option.available).slot_id;
  await rpc(divya, "book_date", { date_id: dateId, slot_id: slot });
  const booked = await rpc(bala, "book_date", { date_id: dateId, slot_id: slot });
  const conversation = booked.date.conversation_id;
  for (const [who, body] of [
    [bala, "Table by the window?"],
    [divya, "Yes. I'll be the one with the book."],
    [bala, "Then I'll bring one too."],
  ]) {
    await rpc(who, "send_message", { id: randomUUID(), conversation_id: conversation, body });
  }

  // An introduction waiting for an answer.
  await introduce(meera, chetan, "You both want a dog one day.", "You both wake early.");

  // A café's own sign-in, and an event of theirs that members can join.
  const partner = (await rpc(owner, "admin_partner_save", {
    partner: { name: "Sunday Run Club", kind: "run_club", city_code: "blr", contact_email: HOST_EMAIL },
  })).id;
  await rpc(owner, "admin_partner_vet", {
    partner_id: partner,
    checklist: {
      video_call: true, two_references: true, venue_permission: true, code_of_conduct: true,
      note: "Sample host",
    },
  });
  const invited = must(
    await call("/functions/v1/admin-invite-user", {
      token: owner.token,
      body: { email: HOST_EMAIL, kind: "partner", partner_id: partner },
    }),
    "invite the café",
  );
  const mail = (await received("email")).findLast((m) => m.to.includes(HOST_EMAIL));
  const link = invited.link ?? mail?.text.match(/http\S+token_hash=\S+/)?.[0];
  const opened = must(
    await call("/functions/v1/auth-verify", {
      body: { type: "magiclink", token_hash: new URL(link).searchParams.get("token_hash") },
    }),
    "the café signs in",
  );
  const host = { token: opened.access_token };
  const at = (days, hours) => {
    const when = new Date(Date.now() + days * 86_400_000);
    when.setUTCHours(hours, 30, 0, 0);
    return when.toISOString();
  };
  const event = (await rpc(host, "partner_event_save", {
    event: {
      title: "Sunday run and coffee",
      description: "Five easy kilometres, then coffee at Filter House.",
      starts_at: at(5, 1), ends_at: at(5, 3), venue_id: venue, capacity: 12, price_paise: 0,
    },
    submit: true,
  })).event_id;
  await rpc(reviewer, "admin_event_decide", { event_id: event, decision: "approve" });
  await rpc(divya, "rsvp_event", { event_id: event, going: true });

  // One profile waiting for your team to read it.
  psql(`update public.profiles set onboarding_state = 'profile_submitted', is_reviewed = false,
    profile_submitted_at = now() where id = '${priya.id}'`);

  return { members: { divya, bala, meera, chetan } };
}
