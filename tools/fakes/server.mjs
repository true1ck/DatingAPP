// Stand-ins for the vendors the functions call, for local development and tests.
// The functions run their normal code against these, so requests, keys and
// error handling are all exercised. Never part of a production image.
//
//   node tools/fakes/server.mjs            (port 8200, FAKES_PORT to change)
//
//   POST /msg91/api/v5/flow   MSG91: prints the message, including sign-in codes
//   POST /resend/emails       Resend
//   POST /webhook             a Slack-compatible incoming webhook
//   GET  /sent?channel=sms|email|webhook     what was received, oldest first
//   DELETE /sent              forget it
//
// Functions run in Docker, so they reach this as http://host.docker.internal:8200
// and only when MILA_ENV is local or ci and the stand-in is switched on.
import { createServer } from "node:http";

const port = Number(process.env.FAKES_PORT ?? 8200);
const sent = [];

function record(entry) {
  sent.push({ ...entry, at: new Date().toISOString() });
  if (sent.length > 1000) sent.shift();
}

async function readJson(request) {
  let raw = "";
  for await (const chunk of request) {
    raw += chunk;
    if (raw.length > 1_000_000) throw new Error("too large");
  }
  return JSON.parse(raw);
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
  "GET /sent": (_request, url) => {
    const channel = url.searchParams.get("channel");
    return [200, sent.filter((s) => !channel || s.channel === channel)];
  },
  "DELETE /sent": () => {
    sent.length = 0;
    return [200, { ok: true }];
  },
};

createServer(async (request, response) => {
  const url = new URL(request.url, "http://fakes");
  const route = routes[`${request.method} ${url.pathname}`];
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
