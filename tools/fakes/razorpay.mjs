// Razorpay, as payments-create-order, payments-reconcile and refunds-send call
// it, and as it calls razorpay-webhook back. The shapes are our reading of the
// vendor's pages, not yet tried against them.
//
//   POST /razorpay/v1/orders, GET /razorpay/v1/orders?receipt=
//   GET  /razorpay/v1/orders/{id}/payments
//   POST /razorpay/v1/payments/{id}/refund, GET /razorpay/v1/payments/{id}/refunds
//   GET  /razorpay/v1/refunds/{id}
//
// Not Razorpay's, for the tests:
//   POST /razorpay/settings  {"webhook_url", "webhook_secret", "drop_webhooks",
//                             "refund_status": "pending"|"processed",
//                             "lose_refund_answers": n}
//   POST /razorpay/pay       {"order_id", "status"?: "captured"|"failed",
//                             "amount"?} what checkout would do
//   POST /razorpay/process   {"refund_id"} finish a pending refund
//   POST /razorpay/deliver   {"event", "payment_id"?, "refund_id"?, "event_id"?,
//                             "secret"?} send (again) one webhook
//   GET  /razorpay/state     everything made so far
//   DELETE /razorpay/state   forget it
import { createHmac, randomBytes } from "node:crypto";

const orders = new Map();
const payments = new Map();
const refunds = new Map();
const defaults = {
  webhook_url: null,
  webhook_secret: null,
  drop_webhooks: false,
  refund_status: "pending",
  lose_refund_answers: 0,
};
let settings = { ...defaults };

const id = (prefix) => `${prefix}_${randomBytes(7).toString("hex")}`;
const now = () => Math.floor(Date.now() / 1000);
const collection = (items) => [200, { entity: "collection", count: items.length, items }];
const bad = (description) => [400, { error: { code: "BAD_REQUEST_ERROR", description } }];
const missing = () => bad("The id provided does not exist");

async function deliver({ event, payment_id, refund_id, event_id, secret }) {
  const refund = refund_id ? refunds.get(refund_id) : undefined;
  const payment = payments.get(payment_id ?? refund?.payment_id);
  if (!settings.webhook_url || (!payment && !refund)) return null;
  const body = JSON.stringify({
    entity: "event",
    account_id: "acc_fake",
    event,
    contains: [...(refund ? ["refund"] : []), ...(payment ? ["payment"] : [])],
    payload: {
      ...(refund ? { refund: { entity: refund } } : {}),
      ...(payment ? { payment: { entity: payment } } : {}),
    },
    created_at: now(),
  });
  const response = await fetch(settings.webhook_url, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-razorpay-event-id": event_id ?? id("evt"),
      "x-razorpay-signature": createHmac("sha256", secret ?? settings.webhook_secret ?? "")
        .update(body).digest("hex"),
    },
    body,
    signal: AbortSignal.timeout(20_000),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}

const announce = (message) =>
  settings.drop_webhooks
    ? Promise.resolve(null)
    : deliver(message).catch((error) => ({ status: 0, body: String(error.message) }));

function refundPayment(payment, { amount, receipt, notes }) {
  const left = payment.amount - payment.amount_refunded;
  if (!payment.captured) return bad("The payment has not been captured yet");
  if (left <= 0) return bad("The payment has been fully refunded already");
  if (!Number.isInteger(amount) || amount < 100 || amount > left) {
    return bad("The total refund amount is greater than the refundable amount");
  }
  const refund = {
    id: id("rfnd"),
    entity: "refund",
    amount,
    currency: payment.currency,
    payment_id: payment.id,
    receipt: receipt ?? null,
    notes: notes ?? [],
    status: settings.refund_status,
    created_at: now(),
  };
  refunds.set(refund.id, refund);
  payment.amount_refunded += amount;
  payment.refund_status = payment.amount_refunded === payment.amount ? "full" : "partial";
  if (payment.refund_status === "full") payment.status = "refunded";
  return [200, refund];
}

const controls = {
  "POST /razorpay/settings": async (body) => {
    settings = { ...settings, ...await body() };
    return [200, { ...settings, webhook_secret: undefined }];
  },
  "POST /razorpay/pay": async (body) => {
    const { order_id, status = "captured", amount } = await body();
    const order = orders.get(order_id);
    if (!order) return missing();
    if (order.status === "paid") return bad("Order already paid");
    const payment = {
      id: id("pay"),
      entity: "payment",
      order_id,
      amount: amount ?? order.amount,
      currency: order.currency,
      status,
      captured: status === "captured",
      method: "upi",
      email: "payer@example.test",
      contact: "+910000000000",
      vpa: "payer@fakeupi",
      amount_refunded: 0,
      refund_status: null,
      notes: [],
      created_at: now(),
    };
    payments.set(payment.id, payment);
    order.status = status === "captured" ? "paid" : "attempted";
    const webhook = await announce({ event: `payment.${status}`, payment_id: payment.id });
    return [200, { payment, webhook }];
  },
  "POST /razorpay/process": async (body) => {
    const refund = refunds.get((await body()).refund_id);
    if (!refund) return missing();
    refund.status = "processed";
    const webhook = await announce({ event: "refund.processed", refund_id: refund.id });
    return [200, { refund, webhook }];
  },
  "POST /razorpay/deliver": async (body) => {
    const sent = await deliver(await body());
    return sent ? [200, sent] : missing();
  },
  "GET /razorpay/state": () => [200, {
    orders: [...orders.values()],
    payments: [...payments.values()],
    refunds: [...refunds.values()],
  }],
  "DELETE /razorpay/state": () => {
    orders.clear();
    payments.clear();
    refunds.clear();
    settings = { ...defaults };
    return [200, { ok: true }];
  },
};

async function api(request, url, path, body) {
  if (!request.headers.authorization?.startsWith("Basic ")) {
    return [401, { error: { code: "BAD_REQUEST_ERROR", description: "Authentication failed" } }];
  }
  const [, kind, key, action] = path.split("/");
  if (request.method === "POST" && path === "/orders") {
    const { amount, currency, receipt, notes } = await body();
    if (!Number.isInteger(amount) || amount < 100 || currency !== "INR") {
      return bad("Order amount or currency is invalid");
    }
    if (String(receipt).length > 40) return bad("receipt may not be greater than 40 characters");
    const order = {
      id: id("order"),
      entity: "order",
      amount,
      currency,
      receipt,
      notes: notes ?? [],
      status: "created",
      created_at: now(),
    };
    orders.set(order.id, order);
    return [200, order];
  }
  if (request.method === "GET" && path === "/orders") {
    const receipt = url.searchParams.get("receipt");
    return collection([...orders.values()].filter((o) => !receipt || o.receipt === receipt));
  }
  if (kind === "orders" && action === "payments") {
    return orders.has(key)
      ? collection([...payments.values()].filter((p) => p.order_id === key))
      : missing();
  }
  if (kind === "payments" && action === "refunds") {
    return collection([...refunds.values()].filter((r) => r.payment_id === key));
  }
  if (kind === "payments" && action === "refund" && request.method === "POST") {
    const payment = payments.get(key);
    if (!payment) return missing();
    const answer = refundPayment(payment, await body());
    if (answer[0] !== 200) return answer;
    // Done, but the answer is lost on the way back.
    if (settings.lose_refund_answers > 0) {
      settings.lose_refund_answers -= 1;
      return [502, { error: { description: "gateway timeout" } }];
    }
    if (answer[1].status === "processed") {
      announce({ event: "refund.processed", refund_id: answer[1].id });
    }
    return answer;
  }
  if (kind === "refunds" && key) {
    return refunds.has(key) ? [200, refunds.get(key)] : missing();
  }
  return undefined;
}

/** [status, body] for a Razorpay or test-control request, else undefined. */
export async function razorpay(request, url, readJson) {
  if (!url.pathname.startsWith("/razorpay/")) return undefined;
  const body = () => readJson(request);
  const control = controls[`${request.method} ${url.pathname}`];
  if (control) return await control(body);
  if (url.pathname.startsWith("/razorpay/v1/")) {
    return await api(request, url, url.pathname.slice("/razorpay/v1".length), body);
  }
  return undefined;
}
