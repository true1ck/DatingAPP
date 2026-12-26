// Chat through a real local stack: a booked date opens it, messages arrive over
// real Realtime sockets, a stranger hears nothing, a money request is held until
// a reviewer lets it through, blocking closes it, and the optional model check
// (against the stand-in) puts an insult in front of a person. Takes a minute or
// two. Run with the local stack up: npm run e2e:chat
import { createPublicKey, randomUUID } from "node:crypto";
import {
  INTERNAL_API,
  check,
  client,
  finish,
  functionEnv,
  listen,
  psql,
  received,
  setUpMember,
  signInByPhone,
  sleep,
  stackEnv,
  staffUser,
  startFakes,
  until,
} from "./lib.mjs";

const env = stackEnv();
const secrets = functionEnv();
const call = client(env);
const FAKES = `http://127.0.0.1:${process.env.FAKES_PORT ?? 8200}`;
const fakes = async (path, method = "GET", body) =>
  (await fetch(`${FAKES}${path}`, { method, body: body && JSON.stringify(body) })).json();
const rpc = (user, name, body) => call(`/rest/v1/rpc/${name}`, { token: user.token, body });

const made = [];
const staff = [];
const sockets = [];
let venue = null;

async function member(name, gender) {
  const user = await signInByPhone(call);
  made.push(user.id);
  setUpMember(user.id, name, gender);
  await rpc(user, "register_device", {
    fcm_token: `${name}-${randomUUID()}-${"x".repeat(30)}`,
    platform: "android",
    app_version: "1.0.0",
  });
  return user;
}

async function socket(token, member, options) {
  const opened = await listen(env, token, member, options);
  sockets.push(opened);
  return opened;
}
const heard = (s, id) => s.events.filter((e) => e.event === "message" && e.row.id === id);

const send = (user, conversation, body, id = randomUUID()) =>
  rpc(user, "send_message", { id, conversation_id: conversation, body });
const read = async (user, conversation) =>
  (await rpc(user, "get_messages", { conversation_id: conversation })).body;

const sendNow = async () => {
  psql("update public.notifications set scheduled_for = now() where sent_at is null");
  await call("/functions/v1/push-send", { headers: { "x-cron-secret": secrets.CRON_SECRET } });
};
const chatPushes = async () =>
  (await received("push")).filter((m) => m.message.data.kind === "new_message");

try {
  await startFakes();
  await fakes("/sent", "DELETE");
  const account = JSON.parse(Buffer.from(secrets.FCM_SERVICE_ACCOUNT, "base64").toString());
  await fakes("/google/keys", "POST", {
    public_key: createPublicKey(account.private_key).export({ type: "spki", format: "pem" }),
  });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);

  // ------------------------------------------------------------ a booked date
  const owner = await staffUser(call, env, "owner");
  const reviewer = await staffUser(call, env, "reviewer");
  staff.push(owner, reviewer);
  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Indiranagar'");
  venue = (await rpc(owner, "admin_venue_save", {
    venue: {
      name: "Talk Cafe",
      address: "3 12th Main",
      city_code: "blr",
      area_id: area,
      lat: 12.97,
      lng: 77.64,
    },
  })).body.id;
  const inThreeDays = psql("select (now() at time zone 'Asia/Kolkata')::date + 3");
  await rpc(owner, "admin_venue_slots_bulk", {
    venue_id: venue,
    weekdays: [1, 2, 3, 4, 5, 6, 7],
    times: ["11:00", "19:00"],
    from_date: inThreeDays,
    weeks: 1,
    capacity: 2,
  });

  const asha = await member("Asha", "woman");
  const ravi = await member("Ravi", "man");
  const omar = await member("Omar", "man");
  const intro = (await rpc(reviewer, "admin_create_intro", {
    a_id: asha.id,
    b_id: ravi.id,
    note_for_a: "You both like long walks.",
    note_for_b: "You both cook on Sundays.",
  })).body.intro_id;
  await rpc(ravi, "respond_to_intro", { intro_id: intro, kind: "yes" });
  const dateId = (await rpc(asha, "respond_to_intro", { intro_id: intro, kind: "yes" })).body.date_id;
  const slot = (await rpc(asha, "get_date_options", { date_id: dateId })).body.options[0].slot_id;
  await rpc(asha, "book_date", { date_id: dateId, slot_id: slot });
  const booked = (await rpc(ravi, "book_date", { date_id: dateId, slot_id: slot })).body;
  const conversation = booked?.date?.conversation_id;
  check("booking opens a chat", booked?.date.status === "booked" && conversation &&
    booked.date.chat_open === true && booked.date.unread === 0, booked);
  const info = (await rpc(asha, "get_conversation", { conversation_id: conversation })).body;
  check("which names the other",
    info.is_open && info.other.first_name === "Ravi" && info.date_id === dateId &&
      info.closes_at && info.closed_at === null, info);

  // ----------------------------------------------------------- over the socket
  const hers = await socket(asha.token);
  const his = await socket(ravi.token);
  // His own channel, and tries at theirs.
  const stranger = await socket(omar.token);
  const atHers = await socket(omar.token, asha.id);
  const nobody = await socket(env.ANON_KEY, ravi.id);
  // The same name asked for openly, without the server's check.
  const openly = await socket(omar.token, ravi.id, { private: false });
  check("both join their own channel", hers.ready && his.ready, [hers.problem, his.problem]);
  check("a stranger joins his own", stranger.ready, stranger.problem);
  check("but not hers", !atHers.ready, atHers.problem);
  check("nor can the signed-out join his", !nobody.ready, nobody.problem);
  await openly.say("message", { id: "forged", conversation_id: conversation, body: "forged" });
  await his.say("message", { id: "forged-2", conversation_id: conversation, body: "forged" });
  await sleep(2000);
  check("nobody can put words on his channel",
    !his.events.some((e) => String(e.row.id).startsWith("forged")), his.events);

  const first = randomUUID();
  const sent = await send(asha, conversation, "Table by the window?", first);
  check("she writes", sent.body?.id === first && sent.body.tip === null, sent.body);
  check("he hears it at once",
    await until(() => heard(his, first).length, 20, 200), his.events);
  check("so does her other screen",
    await until(() => heard(hers, first).length, 20, 200), hers.events);
  check("with nothing about flags, holds or delivery",
    Object.keys(heard(his, first)[0].row).sort().join() ===
      "body,conversation_id,created_at,id,sender_id", heard(his, first)[0].row);
  const again = await send(asha, conversation, "a different text", first);
  check("sending the same id twice stores one",
    again.body?.body === "Table by the window?" &&
      psql(`select count(*) from public.messages where conversation_id = '${conversation}'`) ===
        "1", again.body);

  const card = (await rpc(ravi, "get_date", { date_id: dateId })).body;
  check("he has one unread", card.unread === 1, card);
  await sendNow();
  const push = (await until(async () => {
    const list = await chatPushes();
    return list.length && list;
  }, 30))?.at(-1);
  check("and a push that opens the chat",
    push?.message.data.route === `/dates/${dateId}/chat` &&
      push.message.notification.title === "New message from Asha", push);
  check("which replaces itself and holds no text",
    push?.message.android?.collapse_key === `chat:${conversation}` &&
      !JSON.stringify(push).includes("window"), push);
  await rpc(ravi, "mark_read", { conversation_id: conversation });
  check("reading clears it",
    (await rpc(ravi, "get_date", { date_id: dateId })).body.unread === 0);

  // --------------------------------------------------------------- the stranger
  const peek = await rpc(omar, "get_messages", { conversation_id: conversation });
  check("the stranger can't read", peek.body?.message === "not_found", peek.body);
  const butIn = await send(omar, conversation, "hello you two");
  check("or write", butIn.body?.message === "not_found", butIn.body);
  const rows = await call(`/rest/v1/messages?select=id&conversation_id=eq.${conversation}`, {
    method: "GET",
    token: omar.token,
  });
  check("or select", rows.status === 200 && rows.body.length === 0, rows.body);

  // ------------------------------------------------------------- held for review
  const held = randomUUID();
  const demand = await send(ravi, conversation,
    "Please send 2000 rupees to 9876543210 first", held);
  check("a money request with a number looks sent",
    demand.status === 200 && demand.body.id === held &&
      Object.keys(demand.body).sort().join() === Object.keys(sent.body).sort().join(),
    demand.body);
  check("his socket shows it",
    await until(() => heard(his, held).length, 20, 200), his.events);
  await sleep(3000);
  check("hers hears nothing", heard(hers, held).length === 0, heard(hers, held));
  check("and can't fetch it", !(await read(asha, conversation)).some((m) => m.id === held));
  const table = await call(`/rest/v1/messages?select=id&id=eq.${held}`, {
    method: "GET",
    token: asha.token,
  });
  check("not from the table either", table.body?.length === 0, table.body);

  const queue = (await rpc(reviewer, "admin_moderation_queue", {})).body;
  const item = queue.find((q) => q.item_id === held);
  check("a reviewer sees it with what came before",
    item?.reason === "chat_hold" && item.message_context?.[0]?.body === "Table by the window?",
    item);
  await rpc(reviewer, "admin_moderate", { queue_id: item.queue_id, decision: "approve" });
  check("released, it reaches her then",
    await until(() => heard(hers, held).length, 20, 200), hers.events);
  const released = (await read(asha, conversation)).find((m) => m.id === held);
  check("with the warning", released?.tip === "never_send_money", released);

  check("the stranger's sockets heard none of it",
    [stranger, atHers].every((s) => !s.events.some((e) => e.event === "message")),
    [stranger.events, atHers.events]);
  check("nor did the open or signed-out ones",
    openly.events.length === 0 && nobody.events.length === 0, [openly.events, nobody.events]);

  // ------------------------------------------------------------ the model check
  if (secrets.ANTHROPIC_BASE_URL && secrets.CHAT_SCREEN_MODEL) {
    psql("update public.app_config set value = 'true' where key = 'chat_ai_screening'");
    const insult = randomUUID();
    await send(asha, conversation, "You are pathetic. Call 9876543210", insult);
    const flagged = await until(() =>
      psql(`select reason || ':' || (auto_labels ->> 'verdict') from public.moderation_queue
            where item_id = '${insult}'`), 100, 3000);
    check("switched on, the model check queues an insult for a person",
      flagged === "ai_screen:harassment", flagged);
    const asked = (await received("ai")).at(-1)?.body;
    check("it was sent the words and no names",
      asked && !JSON.stringify(asked).includes("Asha") &&
        !JSON.stringify(asked).includes(asha.id), asked);
  } else {
    console.log("skip the model check: no stand-in set in functions/.env");
  }

  // ------------------------------------------------------------------- blocked
  psql(`insert into public.blocks (blocker_id, blocked_id) values ('${asha.id}', '${ravi.id}')`);
  const late = await send(ravi, conversation, "still there?");
  check("blocked: the chat is closed", late.body?.message === "chat_closed", late.body);
  const closed = (await rpc(ravi, "get_conversation", { conversation_id: conversation })).body;
  check("and says so", closed.is_open === false, closed);
} finally {
  psql("update public.app_config set value = 'false' where key = 'chat_ai_screening'");
  for (const opened of sockets) await opened.close();
  const ids = made.map((id) => `'${id}'`).join(",") || "null";
  const staffIds = staff.map((s) => `'${s.id}'`).join(",") || "null";
  psql(`delete from public.moderation_queue where user_id in (${ids});
        delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
        delete from public.venues where id = ${venue ? `'${venue}'` : "null"};
        delete from auth.users where id in (${ids}) or id in (${staffIds});
        delete from vault.secrets where name in ('project_url', 'cron_secret');`);
}
finish();
