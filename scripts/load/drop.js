// The minutes after the Thursday drop (k6; run by scripts/load/run.mjs):
//   opens  members open the app: their week, each introduced profile and its
//          photos' signed links, as the app asks for them
//   chat   conversations with one side listening live while the other writes
import { check } from "k6";
import { hmac } from "k6/crypto";
import encoding from "k6/encoding";
import exec from "k6/execution";
import { SharedArray } from "k6/data";
import http from "k6/http";
import { Counter, Rate, Trend } from "k6/metrics";
import ws from "k6/ws";

const API = __ENV.API_URL;
const KEY = __ENV.API_KEY;
const SECRET = __ENV.JWT_SECRET;
const members = new SharedArray("members", () => JSON.parse(open(__ENV.MEMBERS_FILE)));
const chats = new SharedArray("chats", () => JSON.parse(open(__ENV.CHATS_FILE)));
const OPENS = Number(__ENV.OPENS);
const SECONDS = Number(__ENV.SECONDS);

const delivery = new Trend("chat_delivery", true);
const sent = new Counter("chat_sent");
const received = new Counter("chat_received");
const failed = new Rate("failed_calls");
const opened = new Counter("opens");

// A third of the members in the first tenth of the time, then a long tail.
// Rates are per 10 s; each step is held, not ramped, so the total is OPENS.
const per10s = (share, part) => Math.max(1, Math.round((OPENS * share * 10) / (SECONDS * part)));
const stages = [[0.3, 0.1], [0.36, 0.3], [0.34, 0.6]].flatMap(([share, part]) => [
  { target: per10s(share, part), duration: "0s" },
  { target: per10s(share, part), duration: `${Math.round(SECONDS * part)}s` },
]);

export const options = {
  scenarios: {
    ...(OPENS > 0
      ? {
        opens: {
          executor: "ramping-arrival-rate",
          startRate: per10s(0.3, 0.1),
          timeUnit: "10s",
          stages,
          preAllocatedVUs: 100,
          maxVUs: 1500,
          exec: "openApp",
        },
      }
      : {}),
    ...(chats.length > 0
      ? {
        chat: {
          executor: "per-vu-iterations",
          vus: chats.length,
          iterations: 1,
          maxDuration: `${SECONDS + 60}s`,
          exec: "chat",
        },
      }
      : {}),
  },
  summaryTrendStats: ["avg", "med", "p(95)", "p(99)", "max"],
  // The plan's service levels.
  thresholds: {
    "http_req_duration{name:get_week_intros}": ["p(95)<400"],
    "http_req_duration{name:get_profile}": ["p(95)<400"],
    "http_req_duration{name:sign_photos}": ["p(95)<400"],
    "http_req_duration{name:send_message}": ["p(95)<400"],
    chat_delivery: ["p(95)<1000"],
    failed_calls: ["rate<0.005"],
  },
};

const b64 = (value) => encoding.b64encode(JSON.stringify(value), "rawurl");

function token(id) {
  const now = Math.floor(Date.now() / 1000);
  const body = `${b64({ alg: "HS256", typ: "JWT" })}.${
    b64({ sub: id, role: "authenticated", aud: "authenticated", iat: now, exp: now + 3600 })
  }`;
  return `${body}.${hmac("sha256", SECRET, body, "base64rawurl")}`;
}

function post(path, body, bearer, name) {
  const response = http.post(`${API}${path}`, JSON.stringify(body), {
    headers: { apikey: KEY, authorization: `Bearer ${bearer}`, "content-type": "application/json" },
    tags: { name },
    timeout: "30s",
  });
  const ok = response.status >= 200 && response.status < 300;
  failed.add(!ok);
  if (!ok && Math.random() < 0.01) console.warn(`${name} ${response.status} ${response.body}`);
  return ok ? response : null;
}

export function openApp() {
  // Each member once, in turn.
  const member = members[exec.scenario.iterationInTest % members.length];
  const bearer = token(member);
  opened.add(1);
  const week = post("/rest/v1/rpc/get_week_intros", {}, bearer, "get_week_intros");
  if (!week) return;
  const data = week.json();
  check(data, { "introduced": (d) => d.intros.length >= 1 });
  if (data.reveal) {
    post("/rest/v1/rpc/mark_drop_seen", { run_id: data.reveal.run_id }, bearer, "mark_drop_seen");
  }
  for (const intro of data.intros) {
    const profile = post("/rest/v1/rpc/get_profile", { user_id: intro.other.id }, bearer,
      "get_profile");
    if (!profile) continue;
    const paths = profile.json().photos.map((p) => p.path).filter((p) => p);
    check(paths, { "photos to sign": (p) => p.length > 0 });
    // As the proxy rewrites POST /storage/v1/object/sign/photos in production.
    post("/functions/v1/storage-sign/photos", { expiresIn: 3600, paths }, bearer, "sign_photos");
  }
}

const uuid = () =>
  "xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx".replace(/x/g, () => (Math.random() * 16 | 0).toString(16));

export function chat() {
  const conversation = chats[exec.scenario.iterationInTest % chats.length];
  const listener = token(conversation.b);
  const writer = token(conversation.a);
  const url = `${API.replace(/^http/, "ws")}/realtime/v1/websocket?apikey=${KEY}&vsn=1.0.0`;
  const topic = `realtime:messages:${conversation.id}`;
  ws.connect(url, {}, (socket) => {
    let ref = 1;
    const say = (event, payload, to = topic) =>
      socket.send(JSON.stringify({ topic: to, event, payload, ref: String(ref++), join_ref: "1" }));
    let listening = false;
    socket.on("open", () => {
      say("phx_join", {
        config: {
          broadcast: { ack: false, self: false },
          presence: { key: "" },
          // New and changed rows, as the app's chat screen listens.
          postgres_changes: ["INSERT", "UPDATE"].map((event) => ({
            event,
            schema: "public",
            table: "messages",
            filter: `conversation_id=eq.${conversation.id}`,
          })),
        },
        access_token: listener,
      });
      socket.setInterval(() => say("heartbeat", {}, "phoenix"), 25_000);
    });
    socket.on("message", (raw) => {
      const message = JSON.parse(raw);
      if (message.event === "system" && message.payload.status === "ok" && !listening) {
        listening = true;
        // One message every 20 seconds or so, spread so that they don't come at once.
        const write = () => {
          const at = Date.now().toString(36);
          if (post("/rest/v1/rpc/send_message",
            { id: uuid(), conversation_id: conversation.id, body: `At ${at} then` }, writer,
            "send_message")) sent.add(1);
        };
        socket.setTimeout(() => {
          write();
          socket.setInterval(write, 20_000);
        }, 1000 + Math.random() * 19_000);
      }
      if (message.event === "postgres_changes") {
        const body = message.payload.data.record.body;
        const at = parseInt(body.split(" ")[1], 36);
        delivery.add(Date.now() - at);
        received.add(1);
      }
    });
    socket.on("error", () => failed.add(true));
    // A few seconds of quiet at the end, for the last message to arrive.
    socket.setTimeout(() => socket.close(), SECONDS * 1000 + 5000);
  });
}
