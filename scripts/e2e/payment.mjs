// The date pass through a real local stack against the Razorpay stand-in
// (tools/fakes): switched on only with keys, ordered once, booked by the signed
// webhook, replayed and forged deliveries, a dropped webhook found by
// reconciliation, refunds sent by pg_cron, a lost answer, money that comes too
// late, receipts and partner shares. Takes about two minutes. Run with the
// local stack up: npm run e2e:payment
import { randomUUID } from "node:crypto";
import {
  INTERNAL_API,
  check,
  client,
  finish,
  functionEnv,
  psql,
  received,
  setUpMember,
  signInByPhone,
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
const cron = (name) =>
  call(`/functions/v1/${name}`, { headers: { "x-cron-secret": secrets.CRON_SECRET } });
const createOrder = (user, dateId, key = randomUUID()) =>
  call("/functions/v1/payments-create-order", {
    token: user.token,
    body: { date_id: dateId },
    headers: { "idempotency-key": key },
  });

const made = [];
const staff = [];
let venue = null;
let partner = null;
const config = psql(
  "select key || '=' || value::text from public.app_config " +
    "where key in ('payments_enabled', 'payments_keys_present') order by key",
).split("\n").map((line) => line.split("="));

async function member(name, gender) {
  const user = await signInByPhone(call);
  made.push(user.id);
  setUpMember(user.id, name, gender);
  return user;
}

const dateOf = (user, dateId) => rpc(user, "get_date", { date_id: dateId }).then((r) => r.body);
const count = (sql) => Number(psql(sql));

/** Introduced by staff, both say yes, she picks a time and he confirms it. */
async function match(reviewer, woman, man) {
  const intro = (await rpc(reviewer, "admin_create_intro", {
    a_id: woman.id,
    b_id: man.id,
    note_for_a: "You both like long walks.",
    note_for_b: "You both cook on Sundays.",
  })).body.intro_id;
  await rpc(man, "respond_to_intro", { intro_id: intro, kind: "yes" });
  const dateId = (await rpc(woman, "respond_to_intro", { intro_id: intro, kind: "yes" })).body
    .date_id;
  return dateId;
}

async function bookBoth(woman, man, dateId) {
  const options = (await rpc(woman, "get_date_options", { date_id: dateId })).body.options;
  const slot = options.find((o) => o.available).slot_id;
  await rpc(woman, "book_date", { date_id: dateId, slot_id: slot });
  const confirmed = await rpc(man, "book_date", { date_id: dateId, slot_id: slot });
  return { options, slot, confirmed: confirmed.body };
}

try {
  await startFakes();
  await fakes("/sent", "DELETE");
  await fakes("/razorpay/state", "DELETE");
  await fakes("/razorpay/settings", "POST", {
    webhook_url: `${env.API_URL}/functions/v1/razorpay-webhook`,
    webhook_secret: secrets.RAZORPAY_WEBHOOK_SECRET,
  });
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
        select vault.create_secret('${INTERNAL_API}', 'project_url');
        select vault.create_secret('${secrets.CRON_SECRET}', 'cron_secret');`);
  psql(`update public.app_config set value = 'false'
        where key in ('payments_enabled', 'payments_keys_present')`);

  // ---------------------------------------------------------- the switches
  const off = await call("/rest/v1/rpc/get_public_config");
  check("off: no date pass", off.body.date_pass.enabled === false, off.body.date_pass);
  psql("update public.app_config set value = 'true' where key = 'payments_enabled'");
  const enabledOnly = await call("/rest/v1/rpc/get_public_config");
  check("switched on, keys not yet reported: still none",
    enabledOnly.body.date_pass.enabled === false, enabledOnly.body.date_pass);
  const reported = await cron("payments-reconcile");
  check("reconciliation reports the keys", reported.status === 200 && reported.body.keys,
    reported);
  const on = await call("/rest/v1/rpc/get_public_config");
  check("now the date pass is on",
    on.body.date_pass.enabled === true && on.body.date_pass.price_paise === 39900,
    on.body.date_pass);
  check("the schedule needs the signature",
    (await call("/functions/v1/refunds-send")).status === 401);

  // -------------------------------------------------- a café and its times
  const owner = await staffUser(call, env, "owner");
  const reviewer = await staffUser(call, env, "reviewer");
  const support = await staffUser(call, env, "support");
  staff.push(owner, reviewer, support);
  const area = psql("select id from public.areas where city_code = 'blr' and name = 'Jayanagar'");
  venue = (await rpc(owner, "admin_venue_save", {
    venue: { name: "Payment Cafe", address: "5 Temple Road", city_code: "blr", area_id: area },
  })).body.id;
  const tomorrow = psql("select (now() at time zone 'Asia/Kolkata')::date + 1");
  await rpc(owner, "admin_venue_slots_bulk", {
    venue_id: venue,
    weekdays: [1, 2, 3, 4, 5, 6, 7],
    times: ["11:00", "19:00"],
    from_date: tomorrow,
    weeks: 1,
    capacity: 3,
  });

  const asha = await member("Asha", "woman");
  const ravi = await member("Ravi", "man");
  psql(`update public.private_details set email = 'ravi.pays@e2e.test'
        where user_id = '${ravi.id}'`);
  partner = psql(`insert into public.partners (name, kind, city_code, contact_email, vetted_at)
    values ('Payment Run Club', 'run_club', 'blr', 'run@e2e.test', now()) returning id`)
    .split("\n")[0];
  psql(`insert into public.partner_members (user_id, partner_id, share_until)
        values ('${ravi.id}', '${partner}', now() + interval '6 months')`);

  // ------------------------------------------------------------ the booking
  const dateId = await match(reviewer, asha, ravi);
  const { options, confirmed } = await bookBoth(asha, ravi, dateId);
  check("times show both journeys",
    options[0].my_travel_minutes > 0 && options[0].their_travel_minutes % 15 === 0 &&
      options[0].their_travel_minutes >= options[0].my_travel_minutes, options[0]);
  check("he is asked to pay, she waits",
    confirmed.needs_payment === true && confirmed.date.step === "pay" &&
      confirmed.date.payer === "me" &&
      confirmed.date.payment.amount_paise === 39900 && confirmed.date.payment.status === null &&
      (await dateOf(asha, dateId)).step === "wait_for_payment", confirmed);

  const hers = await createOrder(asha, dateId);
  check("she can't start his payment",
    hers.status === 403 && hers.body.error.code === "not_payer", hers);
  const key = randomUUID();
  const order = await createOrder(ravi, dateId, key);
  check("he gets an order for checkout",
    order.status === 200 && order.body.order_id?.startsWith("order_") &&
      order.body.amount_paise === 39900 && order.body.currency === "INR" &&
      order.body.key_id === secrets.RAZORPAY_KEY_ID && order.body.name === "Mila" &&
      order.body.prefill.contact === ravi.phone &&
      order.body.prefill.email === "ravi.pays@e2e.test" && order.body.pay_by, order);
  const again = await createOrder(ravi, dateId, key);
  const later = await createOrder(ravi, dateId);
  check("asking again gives the same order",
    again.body.order_id === order.body.order_id && later.body.order_id === order.body.order_id,
    { again: again.body, later: later.body });
  const state = await fakes("/razorpay/state");
  check("with one order at Razorpay, receipted with our payment",
    state.orders.length === 1 && state.orders[0].receipt === order.body.payment_id, state.orders);

  // ------------------------------------------------------------- paying
  const paid = await fakes("/razorpay/pay", "POST", { order_id: order.body.order_id });
  check("the webhook is accepted",
    paid.webhook?.status === 200 && paid.webhook.body.result === "booked", paid.webhook);
  const booked = await dateOf(ravi, dateId);
  check("the date is booked and receipted",
    booked.status === "booked" && booked.payment.status === "captured" &&
      /^MILA\/\d\d-\d\d\/\d{6}$/.test(booked.payment.receipt_number) &&
      booked.cancel_policy.refund_if_i_cancel_now === "full", booked);
  check("the partner's share is in the ledger",
    psql(`select amount_paise from public.partner_ledger where partner_id = '${partner}'`) ===
      "9975");
  check("what was stored has no payer details",
    psql("select count(*) from public.payment_events where payload::text ~ '@|\\+91|vpa'") === "0");

  const eventId = psql(`select provider_event_id from public.payment_events
    where payload #>> '{payload,payment,entity,id}' = '${paid.payment.id}'`);
  const before = psql("select count(*) from public.payment_events");
  for (let i = 0; i < 3; i++) {
    const replay = await fakes("/razorpay/deliver", "POST", {
      event: "payment.captured",
      payment_id: paid.payment.id,
      event_id: eventId,
    });
    check(`replay ${i + 1} is a duplicate`,
      replay.status === 200 && replay.body.result === "duplicate", replay);
  }
  const forged = await fakes("/razorpay/deliver", "POST", {
    event: "payment.captured",
    payment_id: paid.payment.id,
    secret: "not-the-secret",
  });
  check("a forged signature is 401", forged.status === 401, forged);
  check("and nothing more is stored or changed",
    psql("select count(*) from public.payment_events") === before &&
      count(`select count(*) from public.payments where date_id = '${dateId}'`) === 1 &&
      count(`select count(*) from public.partner_ledger where partner_id = '${partner}'`) === 1);

  const receipt = await until(async () =>
    (await received("email")).find((m) => m.to.includes("ravi.pays@e2e.test")), 90, 2000);
  check("the receipt arrives by email",
    receipt?.subject === `Receipt ${booked.payment.receipt_number}` &&
      receipt.text.includes("₹399.00"), receipt);

  // ------------------------------------------------- cancelling and refunding
  const cancelled = await rpc(asha, "cancel_date", {
    date_id: dateId,
    expected_refund: "not_applicable",
  });
  check("she cancels; his money is queued back",
    cancelled.body.date.status === "cancelled" &&
      (await dateOf(ravi, dateId)).payment.refund.status === "pending", cancelled.body);
  const sent = await until(async () =>
    (await fakes("/razorpay/state")).refunds.find((r) => r.payment_id === paid.payment.id),
  90, 2000);
  check("pg_cron sends it within a minute, with our id",
    sent?.amount === 39900 && sent.notes.refund_id === sent.receipt, sent);
  await fakes("/razorpay/process", "POST", { refund_id: sent.id });
  const refunded = await dateOf(ravi, dateId);
  check("processed: refunded in full",
    refunded.payment.status === "refunded" && refunded.payment.refund.status === "processed" &&
      refunded.payment.refund.amount_paise === 39900, refunded.payment);
  check("and the partner's share is taken back",
    psql(`select sum(amount_paise) from public.partner_ledger where partner_id = '${partner}'`) ===
      "0");
  const history = await call(
    `/rest/v1/payments?select=id,user_id,date_id,event_id,purpose,amount_paise,status,` +
      `invoice_number,created_at,updated_at&user_id=eq.${ravi.id}&order=created_at`,
    { method: "GET", token: ravi.token },
  );
  const refunds = await call(
    `/rest/v1/refunds?select=id,payment_id,amount_paise,status,created_at` +
      `&payment_id=in.(${history.body.map((p) => p.id).join(",")})`,
    { method: "GET", token: ravi.token },
  );
  check("his history shows the payment and the refund",
    history.body.length === 1 && refunds.body[0]?.amount_paise === 39900 &&
      psql(`select reason from public.refunds where id = '${refunds.body[0].id}'`) ===
        "cancelled_by_other",
    { history: history.body, refunds: refunds.body });
  const why = await call(`/rest/v1/refunds?select=reason`, { method: "GET", token: ravi.token });
  check("why it was refunded is not his to read", why.status === 403, why.body);
  const peek = await call(`/rest/v1/payments?select=id`, { method: "GET", token: asha.token });
  check("she sees none of it", peek.status === 200 && peek.body.length === 0, peek.body);
  const bought = await call(`/rest/v1/rpc/get_receipt_summaries`, { token: ravi.token, body: {} });
  const what = bought.body[history.body[0].id];
  check("and the history can say where and when it was for",
    Boolean(what?.place) && Boolean(what?.starts_at), bought.body);

  // ---------------------------------------- a webhook that never arrives
  await fakes("/razorpay/settings", "POST", { drop_webhooks: true });
  const meera = await member("Meera", "woman");
  const kiran = await member("Kiran", "man");
  const second = await match(reviewer, meera, kiran);
  await bookBoth(meera, kiran, second);
  const order2 = await createOrder(kiran, second);
  const paid2 = await fakes("/razorpay/pay", "POST", { order_id: order2.body.order_id });
  check("paid, but we haven't heard", paid2.webhook === null &&
    (await dateOf(kiran, second)).step === "pay");
  await cron("payments-reconcile");
  check("not asked about in the first three minutes",
    (await dateOf(kiran, second)).step === "pay");
  psql(`update public.payments set order_created_at = now() - interval '4 minutes',
        checked_at = null where id = '${order2.body.payment_id}'`);
  const found = await cron("payments-reconcile");
  check("reconciliation books it", (await dateOf(kiran, second)).status === "booked",
    found.body);
  await fakes("/razorpay/settings", "POST", { drop_webhooks: false });

  // ------------------------------------- staff refund, and an answer lost
  const paymentId = order2.body.payment_id;
  const reviewerTry = await rpc(reviewer, "admin_refund", {
    payment_id: paymentId,
    amount_paise: 10000,
    note: "Café was closed",
  });
  check("a reviewer can't refund", reviewerTry.body?.message === "not_allowed", reviewerTry.body);
  const partial = await rpc(support, "admin_refund", {
    payment_id: paymentId,
    amount_paise: 10000,
    note: "Café was closed for half an hour",
  });
  check("support refunds part", partial.body?.status === "pending", partial.body);
  await fakes("/razorpay/settings", "POST", { lose_refund_answers: 1 });
  await cron("refunds-send");
  const lost = psql(`select last_error like '%502%' from public.refunds
    where id = '${partial.body.refund_id}'`);
  check("the answer is lost on the way back", lost === "t", lost);
  psql(`update public.refunds set next_attempt_at = now() where id = '${partial.body.refund_id}'`);
  await cron("refunds-send");
  const made2 = (await fakes("/razorpay/state")).refunds.filter(
    (r) => r.payment_id === paid2.payment.id,
  );
  check("the retry finds it instead of paying twice",
    made2.length === 1 && psql(`select razorpay_refund_id from public.refunds
      where id = '${partial.body.refund_id}'`) === made2[0].id, made2);
  await fakes("/razorpay/process", "POST", { refund_id: made2[0].id });
  const listed = (await rpc(support, "admin_payments", {})).body;
  const row = listed.find((p) => p.payment_id === paymentId);
  check("staff see it, partly refunded",
    row?.status === "partially_refunded" && row.refundable_paise === 29900 &&
      row.refunds[0].status === "processed", row);

  // -------------------------------------------------- money that comes too late
  const divya = await member("Divya", "woman");
  const arjun = await member("Arjun", "man");
  const third = await match(reviewer, divya, arjun);
  await bookBoth(divya, arjun, third);
  const order3 = await createOrder(arjun, third);
  await rpc(divya, "cancel_date", { date_id: third, expected_refund: "not_applicable" });
  const late = await fakes("/razorpay/pay", "POST", { order_id: order3.body.order_id });
  check("paid after she cancelled: not booked",
    late.webhook?.body.result === "late_payment", late.webhook);
  await cron("refunds-send");
  const back = (await fakes("/razorpay/state")).refunds.find(
    (r) => r.payment_id === late.payment.id,
  );
  check("and sent straight back", back?.amount === 39900, back);
  await fakes("/razorpay/process", "POST", { refund_id: back.id });
  check("he sees the refund",
    (await dateOf(arjun, third)).payment?.refund?.status === "processed",
    (await dateOf(arjun, third)).payment);

  const tooLate = await createOrder(arjun, third);
  check("nothing left to pay", tooLate.status === 400 &&
    tooLate.body.error.code === "nothing_to_pay", tooLate);

  // ------------------------------------------------------------- switched off
  psql("update public.app_config set value = 'false' where key = 'payments_enabled'");
  const gone = await call("/rest/v1/rpc/get_public_config");
  check("switched off again: no date pass", gone.body.date_pass.enabled === false);
  const nisha = await member("Nisha", "woman");
  const sam = await member("Sam", "man");
  const free = await match(reviewer, nisha, sam);
  const booking = await bookBoth(nisha, sam, free);
  check("and a date is free, with nothing about money",
    booking.confirmed.date.status === "booked" && booking.confirmed.date.payer === "nobody" &&
      booking.confirmed.date.payment === null, booking.confirmed);
} finally {
  const ids = made.map((id) => `'${id}'`).join(",") || "null";
  const staffIds = staff.map((s) => `'${s.id}'`).join(",") || "null";
  psql(`delete from vault.secrets where name in ('project_url', 'cron_secret');
    delete from public.partner_ledger where partner_id = ${partner ? `'${partner}'` : "null"};
    delete from public.refunds where payment_id in
      (select id from public.payments where user_id in (${ids}));
    delete from public.payments where user_id in (${ids});
    delete from public.payment_events;
    delete from public.introductions where a_id in (${ids}) or b_id in (${ids});
    delete from public.venues where id = ${venue ? `'${venue}'` : "null"};
    delete from auth.users where id in (${ids}) or id in (${staffIds});
    delete from public.partners where id = ${partner ? `'${partner}'` : "null"};`);
  for (const [name, value] of config) {
    psql(`update public.app_config set value = '${value}' where key = '${name}'`);
  }
  await fakes("/razorpay/state", "DELETE").catch(() => {});
}
finish();
