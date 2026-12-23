import { assert, assertEquals, assertThrows } from "@std/assert";
import { fcmBody, fcmClient, parseServiceAccount, type ServiceAccount } from "./fcm.ts";

const pair = await crypto.subtle.generateKey(
  {
    name: "RSASSA-PKCS1-v1_5",
    modulusLength: 2048,
    publicExponent: new Uint8Array([1, 0, 1]),
    hash: "SHA-256",
  },
  true,
  ["sign", "verify"],
);
const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
const account: ServiceAccount = {
  projectId: "mila-test",
  clientEmail: "push@mila-test.iam.gserviceaccount.com",
  privateKey: `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n` +
    "-----END PRIVATE KEY-----\n",
  privateKeyId: "k1",
};

const message = {
  title: "You have a new introduction",
  body: "It stays open for 48 hours.",
  data: { kind: "weekly_drop", route: "/intros", notification_id: "n1" },
};

const decode = (part: string) =>
  Uint8Array.from(atob(part.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
const decodeJson = (part: string) => JSON.parse(new TextDecoder().decode(decode(part)));

interface Call {
  url: string;
  headers: Record<string, string>;
  body: string;
}

/** Google and FCM: `answers` are given to the sends in turn, then 200. */
function vendor(answers: Response[] = [], tokenAnswer?: () => Response) {
  const tokens: Call[] = [];
  const sends: Call[] = [];
  const fetchFn = ((url: string | URL | Request, init?: RequestInit) => {
    const call = {
      url: String(url),
      headers: (init?.headers ?? {}) as Record<string, string>,
      body: String(init?.body),
    };
    if (call.url.endsWith("/token")) {
      tokens.push(call);
      return Promise.resolve(
        tokenAnswer?.() ??
          Response.json({ access_token: `t${tokens.length}`, expires_in: 3600 }),
      );
    }
    sends.push(call);
    return Promise.resolve(answers.shift() ?? Response.json({ name: "ok" }));
  }) as typeof fetch;
  let clock = 1_800_000_000_000;
  const client = fcmClient(account, {
    fcmUrl: "http://fcm",
    oauthUrl: "http://google",
    fetchFn,
    now: () => clock,
  });
  return { client, tokens, sends, later: (ms: number) => (clock += ms) };
}

const failure = (status: number, errorCode?: string) =>
  Response.json(
    { error: { status: "X", details: errorCode ? [{ errorCode }] : [] } },
    { status },
  );

Deno.test("signs in with a signed assertion and sends through HTTP v1", async () => {
  const { client, tokens, sends } = vendor();
  assertEquals(await client.send("device-1", message), "sent");

  assertEquals(tokens[0].url, "http://google/token");
  const form = new URLSearchParams(tokens[0].body);
  assertEquals(form.get("grant_type"), "urn:ietf:params:oauth:grant-type:jwt-bearer");
  const [header, claims, signature] = form.get("assertion")!.split(".");
  assertEquals(decodeJson(header), { alg: "RS256", typ: "JWT", kid: "k1" });
  assertEquals(decodeJson(claims), {
    iss: account.clientEmail,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: 1_800_000_000,
    exp: 1_800_003_600,
  });
  assert(
    await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      pair.publicKey,
      decode(signature),
      new TextEncoder().encode(`${header}.${claims}`),
    ),
  );

  assertEquals(sends[0].url, "http://fcm/v1/projects/mila-test/messages:send");
  assertEquals(sends[0].headers.authorization, "Bearer t1");
  assertEquals(JSON.parse(sends[0].body), fcmBody("device-1", message));
});

Deno.test("one token serves many sends and is renewed before it runs out", async () => {
  const { client, tokens, later } = vendor();
  await Promise.all(Array.from({ length: 25 }, (_, i) => client.send(`d${i}`, message)));
  assertEquals(tokens.length, 1);
  later(3200_000);
  await client.send("d", message);
  assertEquals(tokens.length, 1);
  later(200_000);
  await client.send("d", message);
  assertEquals(tokens.length, 2);
});

Deno.test("a withdrawn token is replaced once", async () => {
  const again = vendor([failure(401)]);
  assertEquals(await again.client.send("d", message), "sent");
  assertEquals(again.sends.map((s) => s.headers.authorization), ["Bearer t1", "Bearer t2"]);

  const refused = vendor([failure(401), failure(401)]);
  assertEquals(await refused.client.send("d", message), "auth");
  assertEquals(refused.sends.length, 2);
});

Deno.test("tells a dead token from a passing fault", async () => {
  const cases: [Response, string][] = [
    [failure(404, "UNREGISTERED"), "dead"],
    [failure(404), "dead"],
    [failure(403, "SENDER_ID_MISMATCH"), "dead"],
    [failure(403), "auth"],
    [failure(400, "INVALID_ARGUMENT"), "rejected"],
    [failure(429, "QUOTA_EXCEEDED"), "retry"],
    [failure(500, "INTERNAL"), "retry"],
    [failure(503, "UNAVAILABLE"), "retry"],
  ];
  for (const [answer, outcome] of cases) {
    const { client } = vendor([answer]);
    assertEquals(await client.send("d", message), outcome, `${answer.status}`);
  }
  const offline = fcmClient(account, {
    fcmUrl: "http://fcm",
    oauthUrl: "http://google",
    fetchFn: (() => Promise.reject(new TypeError("offline"))) as typeof fetch,
  });
  assertEquals(await offline.send("d", message), "retry");
});

Deno.test("a refused or unreadable key is an auth fault; a busy Google is not", async () => {
  const bad = vendor([], () => Response.json({ error: "invalid_grant" }, { status: 400 }));
  assertEquals(await bad.client.send("d", message), "auth");
  assertEquals(bad.sends.length, 0);
  const busy = vendor([], () => Response.json({}, { status: 503 }));
  assertEquals(await busy.client.send("d", message), "retry");

  const broken = fcmClient({ ...account, privateKey: "not a key" }, {
    fcmUrl: "http://fcm",
    oauthUrl: "http://google",
    fetchFn: (() => Promise.reject(new Error("unused"))) as typeof fetch,
  });
  assertEquals(await broken.send("d", message), "auth");
});

Deno.test("messages about one thing replace each other", () => {
  // deno-lint-ignore no-explicit-any
  const body = fcmBody("d", { ...message, collapse: "checkin:abc" }) as any;
  assertEquals(body.message.android.collapse_key, "checkin:abc");
  assertEquals(body.message.android.notification.tag, "checkin:abc");
  assertEquals(body.message.apns.headers["apns-collapse-id"], "checkin:abc");
  // deno-lint-ignore no-explicit-any
  const plain = fcmBody("d", message) as any;
  assertEquals(plain.message.android, { priority: "HIGH" });
});

Deno.test("the service account file is read as JSON or base64", () => {
  const file = JSON.stringify({
    project_id: "mila-test",
    client_email: "a@b.c",
    private_key: "k",
  });
  for (const value of [file, btoa(file)]) {
    assertEquals(parseServiceAccount(value).projectId, "mila-test");
  }
  assertThrows(() => parseServiceAccount("{}"));
  assertThrows(() => parseServiceAccount(file.replace("mila-test", "a/b")));
});
