import { assertEquals } from "@std/assert";
import { handleVerify, type VerifyDeps } from "./handler.ts";

const HASH = "a".repeat(56);

function fake(answer: () => Response = () => new Response("{}", { status: 200 })) {
  const counts = new Map<string, number>();
  const sent: { url: string; method: string; headers: Headers; body: unknown }[] = [];
  const settled: [string, string][] = [];
  const deps: VerifyDeps = {
    authUrl: "http://gateway/auth/v1/verify",
    attempt: (key, limit) => {
      const n = counts.get(key) ?? 0;
      if (n >= limit) return Promise.resolve(false);
      counts.set(key, n + 1);
      return Promise.resolve(true);
    },
    settle: (key, outcome) => {
      settled.push([key, outcome]);
      if (outcome === "success") counts.delete(key);
      else counts.set(key, (counts.get(key) ?? 1) - 1);
      return Promise.resolve();
    },
    emailLinkAllowed: (hash) => Promise.resolve(hash === HASH),
    codeMatches: (_phone, typed) => Promise.resolve(typed === "123456"),
    hash: (value) => Promise.resolve(`#${value}`),
    fetch: ((url: string, init: RequestInit) => {
      sent.push({
        url,
        method: init.method!,
        headers: new Headers(init.headers),
        body: init.body ? JSON.parse(String(init.body)) : undefined,
      });
      return Promise.resolve(answer());
    }) as typeof fetch,
  };
  return { deps, sent, counts, settled };
}

const post = (body: unknown, headers: Record<string, string> = {}) =>
  new Request("http://fn/auth-verify", {
    method: "POST",
    headers: { "content-type": "application/json", apikey: "anon", ...headers },
    body: JSON.stringify(body),
  });

const wrong = () =>
  new Response(JSON.stringify({ code: 403, error_code: "otp_expired", msg: "no" }), {
    status: 403,
  });

const code = (phone: string) => ({ type: "sms", phone, token: "000000" });

Deno.test("five wrong codes lock a number, however it is written", async () => {
  const t = fake(wrong);
  for (const phone of ["+919876543210", "919876543210", "+91 98765 43210", "91 9876543210"]) {
    assertEquals((await handleVerify(post(code(phone)), t.deps)).status, 403);
  }
  assertEquals((await handleVerify(post(code("+919876543210")), t.deps)).status, 403);
  const locked = await handleVerify(post(code("+919876543210")), t.deps);
  assertEquals(locked.status, 429);
  assertEquals(locked.headers.get("retry-after"), "900");
  assertEquals((await locked.json()).error_code, "over_request_rate_limit");
  assertEquals(t.sent.length, 5);
  assertEquals(t.sent[0].body, { type: "sms", phone: "919876543210", token: "000000" });
  // Another number isn't affected.
  assertEquals((await handleVerify(post(code("+919800000001")), t.deps)).status, 403);
});

Deno.test("a right code clears the count and returns Auth's answer", async () => {
  let right = false;
  const t = fake(() => right ? new Response('{"access_token":"t"}') : wrong());
  for (let i = 0; i < 4; i++) await handleVerify(post(code("919876543210")), t.deps);
  right = true;
  const res = await handleVerify(post(code("919876543210")), t.deps);
  assertEquals(await res.json(), { access_token: "t" });
  assertEquals(t.counts.has("phone:#919876543210"), false);
});

Deno.test("an Auth failure doesn't count against the number", async () => {
  for (const status of [500, 503, 429]) {
    const t = fake(() => new Response("{}", { status }));
    for (let i = 0; i < 8; i++) {
      assertEquals((await handleVerify(post(code("919876543210")), t.deps)).status, status);
    }
    assertEquals(t.counts.get("phone:#919876543210"), 0);
  }
});

Deno.test("a hash of a number and its code is never passed on", async () => {
  const t = fake();
  const res = await handleVerify(post({ type: "signup", token_hash: "b".repeat(56) }), t.deps);
  assertEquals(res.status, 403);
  assertEquals((await res.json()).error_code, "otp_expired");
  assertEquals(t.sent.length, 0);
});

Deno.test("a staff sign-in link works, and guessing links is limited by address", async () => {
  const t = fake();
  const ok = await handleVerify(
    post({ type: "magiclink", token_hash: HASH }, { "x-mila-client-ip": "203.0.113.9" }),
    t.deps,
  );
  assertEquals(ok.status, 200);
  assertEquals(t.sent[0].body, { type: "magiclink", token_hash: HASH });
  // A success gives the try back and clears nothing.
  assertEquals(t.counts.get("ip:#203.0.113.9"), 0);

  for (let i = 0; i < 10; i++) {
    await handleVerify(
      post({ type: "email", token_hash: "c".repeat(56) }, { "x-mila-client-ip": "203.0.113.9" }),
      t.deps,
    );
  }
  const locked = await handleVerify(
    post({ type: "magiclink", token_hash: HASH }, { "x-mila-client-ip": "203.0.113.9" }),
    t.deps,
  );
  assertEquals(locked.status, 429);
  // Someone at another address can still sign in.
  const other = await handleVerify(
    post({ type: "magiclink", token_hash: HASH }, { "x-mila-client-ip": "203.0.113.10" }),
    t.deps,
  );
  assertEquals(other.status, 200);
});

Deno.test("nothing but the known fields reaches Auth", async () => {
  const t = fake();
  await handleVerify(
    post({ type: "sms", Phone: "919999999999", phone: "919876543210", token: "1", admin: true }),
    t.deps,
  );
  assertEquals(t.sent[0].body, { type: "sms", phone: "919876543210", token: "1" });
  assertEquals(t.sent[0].headers.get("apikey"), "anon");
  assertEquals(t.sent[0].url, "http://gateway/auth/v1/verify");
});

Deno.test("requests Auth could read two ways are refused", async () => {
  const t = fake();
  for (
    const body of [
      [1],
      { type: "sms", token: "1" },
      { type: "sms", phone: "919876543210", email: "a@b.in", token: "1" },
      { type: "sms", phone: "919876543210", token_hash: HASH },
      { type: "sms", phone: ["919876543210"], token: "1" },
      { type: "sms", phone: "98765abc", token: "1" },
    ]
  ) {
    assertEquals((await handleVerify(post(body), t.deps)).status, 400);
  }
  assertEquals(t.sent.length, 0);
});

Deno.test("a clicked link is checked the same way and keeps its redirect", async () => {
  const t = fake(() =>
    new Response(null, { status: 303, headers: { location: "https://x.test/#access_token=a" } })
  );
  const get = (token: string) =>
    new Request(
      `http://fn/auth-verify?token=${token}&type=magiclink&redirect_to=https%3A%2F%2Fx.test`,
    );
  const ok = await handleVerify(get(HASH), t.deps);
  assertEquals([ok.status, ok.headers.get("location")], [303, "https://x.test/#access_token=a"]);
  assertEquals(
    t.sent[0].url,
    `http://gateway/auth/v1/verify?redirect_to=https%3A%2F%2Fx.test&token=${HASH}&type=magiclink`,
  );
  assertEquals((await handleVerify(get("d".repeat(56)), t.deps)).status, 403);
  assertEquals(t.sent.length, 1);
});

Deno.test("with the database down nobody is let past the lock", async () => {
  const t = fake();
  t.deps.attempt = () => Promise.reject(new Error("down"));
  const res = await handleVerify(post(code("919876543210")), t.deps);
  assertEquals(res.status, 503);
  assertEquals(t.sent.length, 0);
});

const banned = () =>
  new Response(JSON.stringify({ code: 403, error_code: "user_banned", msg: "User is banned" }), {
    status: 403,
    headers: { "content-type": "application/json" },
  });

Deno.test("a ban is told only to someone who has the code", async () => {
  const stranger = fake(() =>
    new Response(
      JSON.stringify({
        code: 403,
        error_code: "otp_expired",
        msg: "Token has expired or is invalid",
      }),
      { status: 403, headers: { "content-type": "application/json" } },
    )
  );
  const t = fake(banned);
  const [a, b] = await Promise.all([
    handleVerify(post(code("+919876543210")), t.deps),
    handleVerify(post(code("+919800000001")), stranger.deps),
  ]);
  assertEquals([a.status, await a.json()], [b.status, await b.json()]);
  // With the code that was sent, the account's state is its owner's to know.
  const right = await handleVerify(
    post({ type: "sms", phone: "919876543210", token: "123456" }),
    t.deps,
  );
  assertEquals((await right.json()).error_code, "user_banned");
});

/** Auth words a refusal as the version header asks: the newer shape has no error_code. */
function refusing(word: string, message: string) {
  const t = fake();
  t.deps.fetch = ((_url: string, init: RequestInit) => {
    const newer = new Headers(init.headers).has("x-supabase-api-version");
    const body = newer ? { code: word, message } : { code: 403, error_code: word, msg: message };
    return Promise.resolve(Response.json(body, { status: 403 }));
  }) as typeof fetch;
  return t;
}

Deno.test("a client that asks for the newer answers is told no more about a ban", async () => {
  const version = { "x-supabase-api-version": "2024-01-01" };
  const banned = refusing("user_banned", "User is banned");
  const unknown = refusing("otp_expired", "Token has expired or is invalid");
  const ask = async (t: ReturnType<typeof refusing>) => {
    const res = await handleVerify(post(code("919876543210"), version), t.deps);
    return { status: res.status, headers: [...res.headers], body: await res.json() };
  };
  const answer = await ask(banned);
  assertEquals(answer, await ask(unknown));
  assertEquals(answer.body.error_code, "otp_expired");
});
