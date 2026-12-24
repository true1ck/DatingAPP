import { assertEquals } from "@std/assert";
import { handleSign, type SignDeps } from "./handler.ts";

const PHOTO = "photos/11111111-1111-4111-8111-111111111111/checked/a.jpg";

function fake(answer = () => new Response('{"signedURL":"/x?token=t"}')) {
  const sent: { url: string; headers: Headers; body: unknown }[] = [];
  const deps: SignDeps = {
    signUrl: "http://gateway/storage/v1/object/sign",
    fetch: ((url: string, init: RequestInit) => {
      sent.push({ url, headers: new Headers(init.headers), body: JSON.parse(String(init.body)) });
      return Promise.resolve(answer());
    }) as typeof fetch,
  };
  return { deps, sent };
}

const post = (body: unknown, path = PHOTO, headers: Record<string, string> = {}) =>
  new Request(`http://fn/storage-sign/${path}`, {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
  });

Deno.test("a link of up to an hour is signed with the caller's own token", async () => {
  const t = fake();
  const res = await handleSign(
    post({ expiresIn: 3600, transform: { width: "160", other: 1 } }, PHOTO, {
      apikey: "key",
      authorization: "Bearer member",
      "x-upsert": "true",
    }),
    t.deps,
  );
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { signedURL: "/x?token=t" });
  assertEquals(res.headers.get("access-control-allow-origin"), "*");
  assertEquals(t.sent[0].url, `http://gateway/storage/v1/object/sign/${PHOTO}`);
  assertEquals(t.sent[0].body, { expiresIn: 3600, transform: { width: "160" } });
  assertEquals(t.sent[0].headers.get("authorization"), "Bearer member");
  assertEquals(t.sent[0].headers.get("apikey"), "key");
  assertEquals(t.sent[0].headers.get("x-upsert"), null);
});

Deno.test("several at once, for up to an hour", async () => {
  const t = fake(() => new Response("[]"));
  const paths = ["a/checked/1.jpg", "b/checked/2.jpg"];
  assertEquals((await handleSign(post({ expiresIn: 600, paths }, "photos"), t.deps)).status, 200);
  assertEquals(t.sent[0].url, "http://gateway/storage/v1/object/sign/photos");
  assertEquals(t.sent[0].body, { expiresIn: 600, paths });
});

Deno.test("nothing longer than an hour is signed, however it is written", async () => {
  const t = fake();
  for (
    const expiresIn of [3601, 315360000, "315360000", "3600", 1e99, 60.5, 0, -1, null, [60], true]
  ) {
    const res = await handleSign(post({ expiresIn }), t.deps);
    assertEquals(res.status, 400, JSON.stringify(expiresIn));
    assertEquals((await res.json()).statusCode, "400");
  }
  for (const body of [{}, { ExpiresIn: 60 }, [], "x", null]) {
    assertEquals((await handleSign(post(body), t.deps)).status, 400, JSON.stringify(body));
  }
  assertEquals(t.sent.length, 0);
});

Deno.test("only plain paths are passed on", async () => {
  const t = fake();
  for (const path of ["", "photos/a%2Fb", "photos//a", "photos/a b", "photos/a;b"]) {
    const res = await handleSign(post({ expiresIn: 60 }, path), t.deps);
    assertEquals(res.status, 400, path);
  }
  assertEquals(t.sent.length, 0);
});

Deno.test("Storage's refusal comes back as it is", async () => {
  const body = '{"statusCode":"404","error":"not_found","message":"Object not found"}';
  const t = fake(() =>
    new Response(body, { status: 400, headers: { "content-type": "application/json" } })
  );
  const res = await handleSign(post({ expiresIn: 60 }), t.deps);
  assertEquals([res.status, await res.text()], [400, body]);
  t.deps.fetch = (() => Promise.reject(new TypeError("down"))) as typeof fetch;
  assertEquals((await handleSign(post({ expiresIn: 60 }), t.deps)).status, 503);
});
