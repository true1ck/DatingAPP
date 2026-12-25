// Stand-ins for the vendors the functions call, for local development and tests.
// The functions run their normal code against these, so requests, keys and
// error handling are all exercised. Never part of a production image.
//
//   node tools/fakes/server.mjs            (port 8200, FAKES_PORT to change)
//
//   POST /msg91/api/v5/flow   MSG91: prints the message, including sign-in codes
//   POST /twilio/2010-04-01/Accounts/{sid}/Messages.json
//                             Twilio, the other SMS vendor
//   POST /cashfree/verification/face-liveness, /face-match, /digilocker
//   GET  /cashfree/verification/digilocker, /digilocker/document/AADHAAR
//        and /document/DRIVING_LICENSE
//                             Cashfree identity checks. The shapes are our
//                             reading of the vendor's pages, not yet tried
//   POST /cashfree/settings   what the next checks answer:
//                             {"live": bool, "score": n, "status": "...",
//                              "dob": "DD-MM-YYYY", "name": "..."}
//   POST /resend/emails       Resend
//   POST /webhook             a Slack-compatible incoming webhook
//   /razorpay/...             Razorpay, see razorpay.mjs
//   POST /rekognition         AWS Rekognition, see rekognition.mjs
//   POST /google/token        Google's token endpoint for a service account.
//                             Signatures are checked once a key is given to
//                             POST /google/keys {"public_key": "<PEM>"}
//   POST /fcm/v1/projects/{id}/messages:send
//                             FCM. A device token starting dead- is
//                             unregistered, busy- gets 503, reject- gets 400
//   POST /fcm/settings        {"delay_ms": n} to answer as slowly as a network
//   POST /anthropic/v1/messages
//                             the Messages API, as the chat check uses it:
//                             answers by looking for a few words
//   POST /google-routes/distanceMatrix/v2:computeRouteMatrix
//   GET  /ola/routing/v1/distanceMatrix
//                             travel times: 12 minutes and 3.4 a kilometre in a
//                             straight line, doubled, so that they show
//   POST /api/{project}/envelope/   Sentry: what errors were reported
//   GET  /sent?channel=sms|email|webhook|push|ai|errors|maps   what was received, oldest first
//   GET  /pushes              {"total", "distinct", "repeated": [ids]}, counted
//                             by notification id however many there were
//   DELETE /sent              forget it
//
// Functions run in Docker, so they reach this as http://host.docker.internal:8200
// and only when MILA_ENV is local or ci and the stand-in is switched on.
import { randomUUID, verify } from "node:crypto";
import { createServer } from "node:http";
import { razorpay } from "./razorpay.mjs";
import { rekognition } from "./rekognition.mjs";

const port = Number(process.env.FAKES_PORT ?? 8200);
const sent = [];
const pushes = new Map(); // notification id -> times delivered
const accessTokens = new Set();
let publicKey = null;
let pushDelayMs = 0;
const links = new Map(); // DigiLocker verification_id -> redirect URL
const cashfreeDefaults = {
  live: true,
  score: 0.93,
  status: "AUTHENTICATED",
  dob: "03-02-1996",
  name: "Asha Rao",
};
let cashfreeSays = { ...cashfreeDefaults };

function record(entry) {
  sent.push({ ...entry, at: new Date().toISOString() });
  if (sent.length > 1000) sent.shift();
}

async function readText(request) {
  let raw = "";
  for await (const chunk of request) {
    raw += chunk;
    if (raw.length > 1_000_000) throw new Error("too large");
  }
  return raw;
}

const readJson = async (request) => JSON.parse(await readText(request));

/** The claims of a service account assertion, or null if it isn't one. */
function assertionClaims(assertion) {
  const [header, claims, signature] = String(assertion).split(".");
  if (!signature) return null;
  const decode = (part) => JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
  if (decode(header).alg !== "RS256") return null;
  const signed = Buffer.from(`${header}.${claims}`);
  if (publicKey && !verify("RSA-SHA256", signed, publicKey, Buffer.from(signature, "base64url"))) {
    return null;
  }
  const body = decode(claims);
  const now = Date.now() / 1000;
  const good = body.iss && body.aud === "https://oauth2.googleapis.com/token" &&
    body.scope === "https://www.googleapis.com/auth/firebase.messaging" &&
    body.iat <= now + 60 && body.exp > now && body.exp - body.iat <= 3600;
  return good ? body : null;
}

// A made-up drive: far enough from the straight-line estimate to be told apart.
function driveSeconds(from, to) {
  const rad = (d) => (d * Math.PI) / 180;
  const a = Math.sin(rad(to.lat - from.lat) / 2) ** 2 +
    Math.cos(rad(from.lat)) * Math.cos(rad(to.lat)) * Math.sin(rad(to.lng - from.lng) / 2) ** 2;
  const km = 12742 * Math.asin(Math.sqrt(a));
  return Math.round((12 + km * 3.4) * 2 * 60);
}

const fcmError = (status, name, errorCode) => [
  status,
  { error: { code: status, status: name, details: errorCode ? [{ errorCode }] : [] } },
];

async function fcmSend(request) {
  const bearer = request.headers.authorization?.replace(/^Bearer /, "");
  if (!accessTokens.has(bearer)) return fcmError(401, "UNAUTHENTICATED");
  const { message } = await readJson(request);
  if (!message?.token || !message.notification) {
    return fcmError(400, "INVALID_ARGUMENT", "INVALID_ARGUMENT");
  }
  if (pushDelayMs > 0) await new Promise((resolve) => setTimeout(resolve, pushDelayMs));
  if (message.token.startsWith("dead-")) return fcmError(404, "NOT_FOUND", "UNREGISTERED");
  if (message.token.startsWith("busy-")) return fcmError(503, "UNAVAILABLE", "UNAVAILABLE");
  if (message.token.startsWith("reject-")) {
    return fcmError(400, "INVALID_ARGUMENT", "INVALID_ARGUMENT");
  }
  const id = message.data?.notification_id;
  pushes.set(id, (pushes.get(id) ?? 0) + 1);
  record({ channel: "push", to: message.token, message });
  return [200, { name: `projects/fake/messages/${randomUUID()}` }];
}

// Sentry's ingest: the header, the item header and the event, a line each.
async function sentryEnvelope(request) {
  if (!/sentry_key=\w+/.test(request.headers["x-sentry-auth"] ?? "")) return [401, {}];
  const [, item, event] = (await readText(request)).trim().split("\n").map((l) => JSON.parse(l));
  if (item.type !== "event") return [400, {}];
  record({ channel: "errors", event });
  console.log(`[fake sentry] ${event.tags?.service} ${event.exception?.values?.[0]?.type}`);
  return [200, { id: event.event_id }];
}

async function twilioSend(request) {
  if (!request.headers.authorization?.startsWith("Basic ")) {
    return [401, { code: 20003, message: "authenticate" }];
  }
  const form = new URLSearchParams(await readText(request));
  const to = form.get("To");
  const text = form.get("Body");
  if (!to || !text || !form.get("MessagingServiceSid")) {
    return [400, { code: 21604, message: "missing To, Body or MessagingServiceSid" }];
  }
  // A code is read back by the tests the same way as MSG91's.
  const otp = /^\d{4,10}/.exec(text)?.[0];
  record({ channel: "sms", to, vendor: "twilio", text, variables: otp ? { otp } : {} });
  console.log(`[fake twilio] ${to} ${text}`);
  return [201, { sid: `SM${randomUUID()}`, status: "queued" }];
}

/** Every Cashfree call carries both keys. */
const cashfree = (handler) => async (request, url) =>
  request.headers["x-client-id"] && request.headers["x-client-secret"]
    ? await handler(request, url)
    : [401, { code: "authentication_failed" }];

async function drain(request) {
  // Multipart with pictures: read and thrown away.
  let size = 0;
  for await (const chunk of request) size += chunk.length;
  return size;
}

const routes = {
  "POST /cashfree/settings": async (request) => {
    cashfreeSays = { ...cashfreeDefaults, ...await readJson(request) };
    return [200, cashfreeSays];
  },
  "POST /cashfree/verification/face-liveness": cashfree(async (request) => {
    if (await drain(request) === 0) return [400, { code: "image_missing" }];
    record({ channel: "cashfree", call: "liveness" });
    return [200, { status: "SUCCESS", liveness: cashfreeSays.live }];
  }),
  "POST /cashfree/verification/face-match": cashfree(async (request) => {
    if (await drain(request) === 0) return [400, { code: "image_missing" }];
    record({ channel: "cashfree", call: "face-match" });
    return [200, { status: "SUCCESS", face_match_score: cashfreeSays.score }];
  }),
  "POST /cashfree/verification/digilocker": cashfree(async (request) => {
    const body = await readJson(request);
    if (!body.verification_id || !body.redirect_url) return [400, { code: "invalid_request" }];
    links.set(body.verification_id, body.redirect_url);
    record({
      channel: "cashfree",
      call: "link",
      id: body.verification_id,
      documents: body.document_requested,
    });
    return [200, {
      verification_id: body.verification_id,
      url: `https://digilocker.example.test/${body.verification_id}`,
      status: "PENDING",
    }];
  }),
  "GET /cashfree/verification/digilocker": cashfree((_request, url) => {
    const id = url.searchParams.get("verification_id");
    return links.has(id)
      ? [200, { verification_id: id, status: cashfreeSays.status }]
      : [404, { code: "verification_id_not_found" }];
  }),
  "GET /cashfree/verification/digilocker/document/AADHAAR": cashfree((_request, url) => {
    if (!links.has(url.searchParams.get("verification_id"))) {
      return [404, { code: "verification_id_not_found" }];
    }
    return [200, {
      status: "SUCCESS",
      name: cashfreeSays.name,
      dob: cashfreeSays.dob,
      gender: "F",
      uid: "xxxxxxxx4321",
      photo_link: Buffer.from("not a real photo").toString("base64"),
    }];
  }),
  "GET /cashfree/verification/digilocker/document/DRIVING_LICENSE": cashfree((_request, url) => {
    if (!links.has(url.searchParams.get("verification_id"))) {
      return [404, { code: "verification_id_not_found" }];
    }
    return [200, {
      status: "SUCCESS",
      name: cashfreeSays.name,
      dob: cashfreeSays.dob,
      dl_number: "KA0120150007788",
      photo_link: Buffer.from("not a real photo").toString("base64"),
    }];
  }),
  "POST /msg91/api/v5/flow": async (request) => {
    if (!request.headers.authkey) return [401, { type: "error", message: "missing authkey" }];
    const body = await readJson(request);
    if (!body.template_id || !body.recipients?.length) {
      return [400, { type: "error", message: "missing template_id or recipients" }];
    }
    for (const { mobiles, ...variables } of body.recipients) {
      const to = `+${mobiles}`;
      record({ channel: "sms", to, templateId: body.template_id, variables });
      console.log(`[fake sms] ${to} ${JSON.stringify(variables)}`);
    }
    return [200, { type: "success" }];
  },
  "POST /resend/emails": async (request) => {
    if (!request.headers.authorization?.startsWith("Bearer ")) {
      return [401, { message: "missing API key" }];
    }
    const { from, to, subject, text } = await readJson(request);
    if (!from || !to?.length) return [422, { message: "missing from or to" }];
    record({ channel: "email", from, to, subject, text });
    console.log(`[fake email] ${subject}`);
    return [200, { id: crypto.randomUUID() }];
  },
  "POST /google-routes/distanceMatrix/v2:computeRouteMatrix": async (request) => {
    if (!request.headers["x-goog-api-key"] || !request.headers["x-goog-fieldmask"]) {
      return [403, { error: { code: 403, status: "PERMISSION_DENIED" } }];
    }
    const { origins, destinations, departureTime } = await readJson(request);
    if (!(Date.parse(departureTime) > Date.now())) {
      return [400, { error: { code: 400, status: "INVALID_ARGUMENT" } }];
    }
    if (origins.length * destinations.length > 625) {
      return [400, { error: { code: 400, status: "INVALID_ARGUMENT" } }];
    }
    const point = (w) => {
      const { latitude: lat, longitude: lng } = w.waypoint.location.latLng;
      return { lat, lng };
    };
    record({ channel: "maps", provider: "google", elements: origins.length * destinations.length });
    return [200, origins.flatMap((o, originIndex) =>
      destinations.map((d, destinationIndex) => ({
        originIndex,
        destinationIndex,
        duration: `${driveSeconds(point(o), point(d))}s`,
        condition: "ROUTE_EXISTS",
      })))];
  },
  "GET /ola/routing/v1/distanceMatrix": (_request, url) => {
    if (!url.searchParams.get("api_key")) return [401, { status: "UNAUTHORIZED" }];
    const points = (name) =>
      url.searchParams.get(name).split("|").map((p) => {
        const [lat, lng] = p.split(",").map(Number);
        return { lat, lng };
      });
    const origins = points("origins");
    const destinations = points("destinations");
    record({ channel: "maps", provider: "ola", elements: origins.length * destinations.length });
    return [200, {
      status: "SUCCESS",
      rows: origins.map((o) => ({
        elements: destinations.map((d) => ({ status: "OK", duration: driveSeconds(o, d) })),
      })),
    }];
  },
  "POST /webhook": async (request) => {
    const body = await readJson(request);
    record({ channel: "webhook", body });
    console.log(`[fake webhook] ${body.text ?? ""}`);
    return [200, { ok: true }];
  },
  "POST /anthropic/v1/messages": async (request) => {
    if (!request.headers["x-api-key"] || !request.headers["anthropic-version"]) {
      return [401, { type: "error", error: { type: "authentication_error" } }];
    }
    const body = await readJson(request);
    if (!body.model || !body.max_tokens || !body.messages?.length) {
      return [400, { type: "error", error: { type: "invalid_request_error" } }];
    }
    record({ channel: "ai", body });
    const last = JSON.parse(body.messages[0].content).at(-1)?.text ?? "";
    const verdict = /money|crypto|otp/i.test(last)
      ? "scam"
      : /idiot|pathetic|hate you/i.test(last) ? "harassment" : "ok";
    console.log(`[fake ai] ${verdict}`);
    return [200, {
      type: "message",
      role: "assistant",
      content: [{ type: "text", text: JSON.stringify({ verdict }) }],
      stop_reason: "end_turn",
    }];
  },
  "POST /google/keys": async (request) => {
    publicKey = (await readJson(request)).public_key;
    return [200, { ok: true }];
  },
  "POST /google/token": async (request) => {
    const form = new URLSearchParams(await readText(request));
    if (form.get("grant_type") !== "urn:ietf:params:oauth:grant-type:jwt-bearer" ||
      !assertionClaims(form.get("assertion"))) {
      return [400, { error: "invalid_grant" }];
    }
    const token = `fake-${randomUUID()}`;
    accessTokens.add(token);
    return [200, { access_token: token, expires_in: 3600, token_type: "Bearer" }];
  },
  "POST /fcm/settings": async (request) => {
    pushDelayMs = Number((await readJson(request)).delay_ms) || 0;
    return [200, { ok: true }];
  },
  "GET /pushes": () => [200, {
    total: [...pushes.values()].reduce((a, b) => a + b, 0),
    distinct: pushes.size,
    repeated: [...pushes].filter(([, times]) => times > 1).map(([id]) => id),
  }],
  "GET /sent": (_request, url) => {
    const channel = url.searchParams.get("channel");
    return [200, sent.filter((s) => !channel || s.channel === channel)];
  },
  "DELETE /sent": () => {
    sent.length = 0;
    pushes.clear();
    return [200, { ok: true }];
  },
};

createServer(async (request, response) => {
  const url = new URL(request.url, "http://fakes");
  const posted = request.method === "POST" ? url.pathname : "";
  const route = routes[`${request.method} ${url.pathname}`] ??
    (/^\/fcm\/v1\/projects\/[^/]+\/messages:send$/.test(posted)
      ? fcmSend
      : /^\/twilio\/2010-04-01\/Accounts\/[^/]+\/Messages\.json$/.test(posted)
      ? twilioSend
      : /^\/api\/\d+\/envelope\/$/.test(posted)
      ? sentryEnvelope
      : undefined);
  let status = 404;
  let body = { message: "not found" };
  try {
    if (route) [status, body] = await route(request, url);
    else {
      [status, body] = await rekognition(request, url) ??
        await razorpay(request, url, readJson) ?? [status, body];
    }
  } catch {
    [status, body] = [400, { message: "unreadable request" }];
  }
  response.writeHead(status, { "content-type": "application/json" });
  response.end(JSON.stringify(body));
}).listen(port, process.env.FAKES_HOST ?? "0.0.0.0", () => {
  console.log(`fakes listening on ${port}`);
});
