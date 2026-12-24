import { assertEquals } from "@std/assert";
import { ANSWER_MS, handleOtp, type OtpDeps } from "./handler.ts";

const MEMBER = "919876543210";
const UNKNOWN = "919800000001";

/** Auth as it answers from outside: it tells a number with an account apart. */
function auth(body: { phone?: string; create_user?: boolean }): Response {
  if (body.phone !== MEMBER && body.create_user === false) {
    return new Response('{"code":422,"error_code":"otp_disabled"}', {
      status: 422,
      headers: { "content-type": "application/json", "x-sb-error-code": "otp_disabled" },
    });
  }
  return new Response("{}", { headers: { "content-type": "application/json" } });
}

function fake(answer = auth) {
  // The counter as the database keeps it, with a clock the test can move.
  const counts: { key: string; at: number }[] = [];
  const clock = { seconds: 0 };
  const marks = {
    get size() {
      return new Set(counts.map((c) => c.key)).size;
    },
  };
  const sent: { url: string; headers: Headers; body: Record<string, unknown> }[] = [];
  const pending: Promise<unknown>[] = [];
  const counted: [string, string | null][] = [];
  const waited: number[] = [];
  const deps: OtpDeps = {
    authUrl: "http://gateway/auth/v1/otp",
    attempt: (key, limit, windowSeconds) => {
      const recent = counts.filter((c) => c.key === key && c.at >= clock.seconds - windowSeconds);
      if (recent.length >= limit) return Promise.resolve(false);
      counts.push({ key, at: clock.seconds });
      return Promise.resolve(true);
    },
    giveBack: (key) => {
      counts.splice(counts.findLastIndex((c) => c.key === key), 1);
      return Promise.resolve();
    },
    countSilent: (phone, ip) => {
      counted.push([phone, ip]);
      return Promise.resolve();
    },
    hash: (value) => Promise.resolve(`#${value}`),
    fetch: ((url: string, init: RequestInit) => {
      const body = JSON.parse(String(init.body));
      sent.push({ url, headers: new Headers(init.headers), body });
      return Promise.resolve(answer(body));
    }) as typeof fetch,
    later: (work) => void pending.push(work),
    wait: (ms) => {
      waited.push(ms);
      return Promise.resolve();
    },
  };
  return { deps, sent, marks, pending, clock, counted, waited };
}

const post = (body: unknown, headers: Record<string, string> = {}, query = "") =>
  new Request(`http://fn/auth-otp${query}`, {
    method: "POST",
    headers: { "content-type": "application/json", apikey: "anon", ...headers },
    body: JSON.stringify(body),
  });

async function answer(t: ReturnType<typeof fake>, body: unknown) {
  const res = await handleOtp(post(body), t.deps);
  return { status: res.status, headers: [...res.headers], text: await res.text() };
}

Deno.test("without account creation every number gets the same answer, again and again", async () => {
  const t = fake();
  const first = await answer(t, { phone: `+${MEMBER}`, create_user: false });
  assertEquals(first.status, 200);
  assertEquals(first.text, "{}");
  for (const phone of [`+${UNKNOWN}`, `+${MEMBER}`, `+${UNKNOWN}`]) {
    assertEquals(await answer(t, { phone, create_user: false }), first);
  }
  // Auth is still asked, so a member still gets a code.
  assertEquals(t.pending.length, 4);
  assertEquals(t.sent[0].body, { phone: MEMBER, create_user: false });
});

Deno.test("a number without an account is counted like one the hook counts", async () => {
  const t = fake();
  const ask = async (body: unknown, headers: Record<string, string> = {}) => {
    await handleOtp(post(body, headers), t.deps);
    await Promise.all(t.pending);
  };
  // The hook counts the member: Auth calls it to send the code.
  await ask({ phone: `+${MEMBER}`, create_user: false });
  assertEquals(t.counted, []);
  // For a number Auth refuses, the hook is never called: counted here, against the
  // address the hook would have been given.
  const from = { "x-forwarded-for": "203.0.113.9, 10.0.0.2" };
  await ask({ phone: `+${UNKNOWN}`, create_user: false }, from);
  await ask({ phone: "+91 98000 00001", create_user: false });
  assertEquals(t.counted, [[`+${UNKNOWN}`, "203.0.113.9"], [`+${UNKNOWN}`, null]]);
  // Nothing the hook would refuse to text, and no email.
  await ask({ phone: "14155550100", create_user: false });
  await ask({ email: "a@example.test", create_user: false });
  assertEquals(t.counted.length, 2);
});

Deno.test("only Auth saying there is no account counts one", async () => {
  for (
    const answer of [
      () => new Response('{"error_code":"over_request_rate_limit"}', { status: 429 }),
      () => new Response('{"error_code":"validation_failed"}', { status: 422 }),
      () => new Response("not json", { status: 422 }),
      () => new Response("{}"),
    ]
  ) {
    const t = fake(answer);
    await handleOtp(post({ phone: UNKNOWN, create_user: false }), t.deps);
    await Promise.all(t.pending);
    assertEquals(t.counted, []);
  }
  // Auth words the refusal another way for a newer client.
  const t = fake(() => new Response('{"code":"otp_disabled"}', { status: 422 }));
  await handleOtp(post({ phone: UNKNOWN, create_user: false }), t.deps);
  await Promise.all(t.pending);
  assertEquals(t.counted.length, 1);
});

Deno.test("the answer doesn't wait for Auth, and a failure there stays there", async () => {
  const t = fake();
  t.deps.fetch = (() => new Promise<Response>(() => {})) as typeof fetch;
  assertEquals((await handleOtp(post({ phone: MEMBER, create_user: false }), t.deps)).status, 200);
  t.deps.fetch = (() => Promise.reject(new TypeError("down"))) as typeof fetch;
  assertEquals((await handleOtp(post({ phone: MEMBER, create_user: false }), t.deps)).status, 200);
  await t.pending[1];
});

Deno.test("asking to create right afterwards can't tell the numbers apart", async () => {
  // Auth now refuses the number it has just sent a code to.
  const t = fake((body) =>
    body.phone === MEMBER && body.create_user
      ? new Response('{"error_code":"over_sms_send_rate_limit"}', { status: 429 })
      : auth(body)
  );
  const results = [];
  for (const phone of [MEMBER, UNKNOWN]) {
    await answer(t, { phone, create_user: false });
    results.push(await answer(t, { phone, create_user: true }));
  }
  assertEquals(results[0], results[1]);
  assertEquals([results[0].status, results[0].text], [200, "{}"]);
  // Nobody's code is held back: Auth is still asked.
  assertEquals(t.sent.map((s) => s.body.create_user), [false, true, false, true]);
});

Deno.test("what quiet requests used up stays hidden for as long as it is used up", async () => {
  // Five codes an hour: quiet requests use them up for a member only.
  let used = 0;
  const t = fake((body) => {
    if (body.phone === MEMBER && ++used > 5) return new Response("{}", { status: 429 });
    return auth(body);
  });
  for (const phone of [MEMBER, UNKNOWN]) {
    for (let i = 0; i < 5; i++) await answer(t, { phone, create_user: false });
  }
  t.clock.seconds = 50 * 60;
  assertEquals(
    await answer(t, { phone: MEMBER, create_user: true }),
    await answer(t, { phone: UNKNOWN, create_user: true }),
  );
});

Deno.test("the member app gets Auth's own answers", async () => {
  const refusal = () =>
    new Response('{"error_code":"over_sms_send_rate_limit"}', {
      status: 429,
      headers: {
        "content-type": "application/json",
        "retry-after": "29",
        "x-sb-error-code": "over_sms_send_rate_limit",
        "set-cookie": "a=b",
      },
    });
  const t = fake(refusal);
  const res = await handleOtp(
    post(
      { phone: "+91 98765 43210", data: {}, create_user: true, channel: "sms" },
      { "x-mila-client-ip": "203.0.113.9", "x-forwarded-for": "203.0.113.9,10.0.0.2", cookie: "c" },
    ),
    t.deps,
  );
  assertEquals(res.status, 429);
  assertEquals(await res.json(), { error_code: "over_sms_send_rate_limit" });
  assertEquals(res.headers.get("retry-after"), "29");
  assertEquals(res.headers.get("x-sb-error-code"), "over_sms_send_rate_limit");
  assertEquals(res.headers.get("set-cookie"), null);
  assertEquals(t.pending.length, 0);
  assertEquals(t.sent[0].body, { phone: MEMBER, create_user: true });
  assertEquals(t.sent[0].headers.get("x-mila-client-ip"), "203.0.113.9");
  assertEquals(t.sent[0].headers.get("x-forwarded-for"), "203.0.113.9,10.0.0.2");
  assertEquals(t.sent[0].headers.get("cookie"), null);
});

Deno.test("by email nothing is said either way", async () => {
  const refused = () => new Response('{"error_code":"signup_disabled"}', { status: 403 });
  for (const create_user of [true, false, undefined]) {
    const t = fake(refused);
    const res = await handleOtp(
      post({ email: "a@example.test", create_user }, {}, "?redirect_to=https%3A%2F%2Fx.test%2F"),
      t.deps,
    );
    assertEquals([res.status, await res.text()], [200, "{}"]);
    assertEquals(t.sent[0].url, "http://gateway/auth/v1/otp?redirect_to=https%3A%2F%2Fx.test%2F");
    assertEquals(t.marks.size, 0);
  }
});

Deno.test("only the fields it knows go on, under exactly those names", async () => {
  const t = fake();
  await answer(t, {
    phone: MEMBER,
    create_user: false,
    Create_User: true,
    CREATE_USER: true,
    x: 1,
  });
  assertEquals(t.sent[0].body, { phone: MEMBER, create_user: false });
  for (
    const body of [
      { phone: MEMBER, create_user: "false" },
      { phone: MEMBER, create_user: 0 },
      { phone: MEMBER, email: "a@example.test" },
      { phone: "12" },
      { phone: [MEMBER] },
      {},
      [MEMBER],
      null,
    ]
  ) {
    assertEquals((await answer(t, body)).status, 400, JSON.stringify(body));
  }
  assertEquals(t.sent.length, 1);
});

Deno.test("what Auth would use only to make an account never reaches it", async () => {
  // Auth uses these only when it makes an account.
  const extras = {
    data: { name: "x" },
    channel: "whatsapp",
    code_challenge: "a".repeat(43),
    code_challenge_method: "s256",
    password: "x",
  };
  for (const create_user of [true, false, undefined]) {
    const t = fake();
    await answer(t, { phone: MEMBER, create_user, ...extras });
    assertEquals(
      t.sent[0].body,
      create_user === undefined ? { phone: MEMBER } : { phone: MEMBER, create_user },
    );
  }
  // A captcha token is all of its own that goes, and a link's challenge only with an email.
  const t = fake();
  await answer(t, {
    phone: MEMBER,
    gotrue_meta_security: { captcha_token: "t", data: { x: 1 } },
  });
  await handleOtp(
    post({ email: "a@example.test", ...extras }, { "content-type": "text/plain" }),
    t.deps,
  );
  assertEquals(t.sent[0].body, { phone: MEMBER, gotrue_meta_security: { captcha_token: "t" } });
  assertEquals(t.sent[1].body, {
    email: "a@example.test",
    code_challenge: "a".repeat(43),
    code_challenge_method: "s256",
  });
  assertEquals(t.sent[1].headers.get("content-type"), "application/json");
});

Deno.test("a body longer than a sign-in form is refused unread", async () => {
  const t = fake();
  const big = await answer(t, { phone: MEMBER, data: { x: "a".repeat(9000) } });
  assertEquals(big.status, 400);
  // Sent in pieces, so that no length is announced, and without an end.
  let pulled = 0;
  const endless = new ReadableStream<Uint8Array>({
    pull: (controller) => {
      pulled++;
      controller.enqueue(new Uint8Array(1024).fill(32));
    },
  });
  const res = await handleOtp(
    new Request("http://fn/auth-otp", { method: "POST", body: endless }),
    t.deps,
  );
  assertEquals(res.status, 400);
  assertEquals(pulled < 20, true, `${pulled} pieces were read`);
  assertEquals(t.sent.length, 0);
});

Deno.test("no code request is answered before the same moment", async () => {
  for (const create_user of [true, false]) {
    const t = fake();
    let open = () => {};
    t.deps.wait = (ms) => {
      t.waited.push(ms);
      return new Promise((resolve) => open = resolve);
    };
    let answered = false;
    const asked = handleOtp(post({ phone: UNKNOWN, create_user }), t.deps).then((res) => {
      answered = true;
      return res;
    });
    // Long enough for Auth's stand-in to have answered.
    await new Promise((resolve) => setTimeout(resolve, 20));
    assertEquals([t.sent.length, answered], [1, false]);
    open();
    assertEquals((await asked).status, 200);
    assertEquals(t.waited, [ANSWER_MS]);
  }
  // What can't be asked at all waits too.
  const t = fake();
  await answer(t, { phone: "12" });
  t.deps.attempt = () => Promise.reject(new Error("database: down"));
  await answer(t, { phone: MEMBER });
  assertEquals(t.waited, [ANSWER_MS, ANSWER_MS]);
});

Deno.test("no database, no code; and nothing but POST", async () => {
  const t = fake();
  t.deps.attempt = () => Promise.reject(new Error("database: down"));
  for (const create_user of [false, true]) {
    assertEquals((await answer(t, { phone: MEMBER, create_user })).status, 503);
  }
  assertEquals(t.sent.length, 0);
  const get = await handleOtp(new Request("http://fn/auth-otp"), t.deps);
  assertEquals(get.status, 405);
  const preflight = await handleOtp(
    new Request("http://fn/auth-otp", { method: "OPTIONS" }),
    t.deps,
  );
  assertEquals(preflight.status, 204);
  assertEquals(preflight.headers.get("access-control-allow-origin"), "*");
});
