import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { frames, limiter, maskPath, parseDsn, reported, scrub, sendReport } from "./report.ts";

// The same cases the Edge Functions' and the engine's scrubbers are held to. Read,
// not imported: the site's image is built without supabase/.
const cases = JSON.parse(
  readFileSync(new URL("../../../supabase/functions/_shared/scrub_cases.json", import.meta.url), "utf8"),
) as { in: string; out: string }[];

test("messages are scrubbed as everywhere else", () => {
  for (const c of cases) assert.equal(scrub(c.in), c.out, c.in);
});

test("addresses lose their codes and ids", () => {
  assert.equal(maskPath("/s/AbC123_secret-token?x=1"), "/s/[code]");
  assert.equal(maskPath("/i/ROHAN7"), "/i/[code]");
  assert.equal(
    maskPath("/admin/members/4b612991-0225-4864-836e-8a1134e7d462"),
    "/admin/members/[id]",
  );
  assert.equal(maskPath("/privacy"), "/privacy");
});

test("stacks of both shapes are read, without the machine's folders", () => {
  assert.deepEqual(frames("Error: x\n    at save (/srv/app/apps/web/lib/a.ts:3:9)"), [
    { function: "save", filename: "apps/web/lib/a.ts", lineno: 3, colno: 9 },
  ]);
  assert.deepEqual(frames("save@https://mila.example/_next/static/c.js:1:20"), [
    { function: "save", filename: "_next/static/c.js", lineno: 1, colno: 20 },
  ]);
});

test("an error is sent as one envelope, scrubbed", async () => {
  const calls: { url: string; body: string }[] = [];
  const fake = (async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), body: String(init?.body) });
    return new Response("{}");
  }) as typeof fetch;
  const sent = await sendReport(
    reported(new Error("no user asha@example.com")),
    { service: "web", function: "/admin/members/[id]" },
    { dsn: "https://k@s.test/1", fetch: fake, allow: () => true },
  );
  assert.equal(sent, true);
  assert.equal(calls[0]!.url, "https://s.test/api/1/envelope/");
  const lines = calls[0]!.body.trim().split("\n").map((line) => JSON.parse(line));
  assert.equal(lines[2].exception.values[0].value, "no user [address]");
  assert.equal(lines[2].tags.service, "web");
  assert.equal("request" in lines[2], false);
});

test("nothing is sent without a DSN or past the limit", async () => {
  assert.equal(parseDsn("nope"), null);
  assert.equal(
    await sendReport(reported("x"), { service: "web", function: "f" }, { dsn: "" }),
    false,
  );
  const allow = limiter(2);
  assert.deepEqual([allow(1000), allow(1001), allow(1002), allow(61_001)], [true, true, false, true]);
});
