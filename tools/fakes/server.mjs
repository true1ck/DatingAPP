// Stand-ins for the vendors the functions call, for local development and tests.
// The functions run their normal code against these, so requests, keys and
// error handling are all exercised. Never part of a production image.
//
//   node tools/fakes/server.mjs            (port 8200, FAKES_PORT to change)
//
//   POST /msg91/api/v5/flow   MSG91: prints the message, including sign-in codes
//   POST /resend/emails       Resend
//   POST /webhook             a Slack-compatible incoming webhook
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
//   GET  /sent?channel=sms|email|webhook|push|ai   what was received, oldest first
//   GET  /pushes              {"total", "distinct", "repeated": [ids]}, counted
//                             by notification id however many there were
//   DELETE /sent              forget it
//
// Functions run in Docker, so they reach this as http://host.docker.internal:8200
// and only when MILA_ENV is local or ci and the stand-in is switched on.
import { randomUUID, verify } from "node:crypto";
import { createServer } from "node:http";

const port = Number(process.env.FAKES_PORT ?? 8200);
const sent = [];
const pushes = new Map(); // notification id -> times delivered
const accessTokens = new Set();
let publicKey = null;
let pushDelayMs = 0;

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

const routes = {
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
  const route = routes[`${request.method} ${url.pathname}`] ??
    (request.method === "POST" && /^\/fcm\/v1\/projects\/[^/]+\/messages:send$/.test(url.pathname)
      ? fcmSend
      : undefined);
  let status = 404;
  let body = { message: "not found" };
  try {
    if (route) [status, body] = await route(request, url);
  } catch {
    [status, body] = [400, { message: "unreadable request" }];
  }
  response.writeHead(status, { "content-type": "application/json" });
  response.end(JSON.stringify(body));
}).listen(port, process.env.FAKES_HOST ?? "0.0.0.0", () => {
  console.log(`fakes listening on ${port}`);
});
