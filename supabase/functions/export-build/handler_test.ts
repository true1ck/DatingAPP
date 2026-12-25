import { assert, assertEquals, assertStringIncludes } from "@std/assert";
import { type BuildDeps, buildExports, type Claim } from "./handler.ts";

const claim: Claim = { request_id: "r1", user_id: "u1" };

function fake(claims: Claim[], overrides: Partial<BuildDeps> = {}) {
  const uploads: [string, string][] = [];
  const finished: [string, string | null, string | null][] = [];
  const deps: BuildDeps = {
    claim: () => Promise.resolve(claims),
    data: () =>
      Promise.resolve({
        generated_at: "2026-12-24T12:30:00+00:00",
        account: { id: "u1", joined_at: "2026-12-01T20:00:00+00:00", email: null },
        profile: {
          gender: "woman",
          job_title: "</script><b>no_show</b>",
          birth_date: "1995-03-07",
        },
        photos: [{ storage_path: "u1/checked/a.jpg", position: 0, face_found: true }],
        payments: [{ for: "date_pass", amount_paise: 39900, refunds: [] }],
      }),
    photo: () => Promise.resolve({ type: "image/jpeg", bytes: new Uint8Array([1, 2, 3]) }),
    upload: (path, content) => {
      uploads.push([path, content]);
      return Promise.resolve();
    },
    finish: (...args) => {
      finished.push(args);
      return Promise.resolve();
    },
    ...overrides,
  };
  return { deps, uploads, finished };
}

/** The data kept inside the page, for moving it elsewhere. */
function inside(page: string) {
  return JSON.parse(page.match(/<script type="application\/json" id="data">(.*?)<\/script>/s)![1]);
}

Deno.test("writes one page in the member's folder that a person can read", async () => {
  const { deps, uploads, finished } = fake([claim]);
  assertEquals(await buildExports(deps), { built: 1, failed: 0 });
  const [path, page] = uploads[0];
  assertEquals(path, "u1/r1.html");
  assertEquals(finished, [["r1", "u1/r1.html", null]]);

  assertStringIncludes(page, "<h2>Your account</h2>");
  assertStringIncludes(page, "<h2>Payments</h2>");
  // Indian time, rupees and plain words.
  assertStringIncludes(page, "2 Dec 2026, 1:30 am");
  assertStringIncludes(page, "7 Mar 1995");
  assertStringIncludes(page, "<dt>Amount</dt><dd>₹399</dd>");
  assertStringIncludes(page, "<dt>For</dt><dd>Date pass</dd>");
  assertStringIncludes(page, "<dt>Email</dt><dd>None</dd>");
  assertStringIncludes(page, "<dt>Face found</dt><dd>Yes</dd>");
  assert(!page.includes("amount_paise</dt>"));
  // The photo is in the file, so there is no link to run out.
  assertStringIncludes(page, 'src="data:image/jpeg;base64,AQID"');
  assert(!page.includes("storage_path"));
});

Deno.test("what a café said of them is in the copy", async () => {
  const { deps, uploads } = fake([claim], {
    data: () =>
      Promise.resolve({
        cafe_record: [{ at: "2026-12-01T13:30:00+00:00", venue: "Corner", you_came: false }],
      }),
  });
  await buildExports(deps);
  const page = uploads[0][1];
  assertStringIncludes(page, "<h2>What cafés told us about your dates</h2>");
  assertStringIncludes(page, "<dt>The café says you came</dt><dd>No</dd>");
  assertStringIncludes(page, "1 Dec 2026, 7:00 pm");
});

Deno.test("what a member wrote is shown as written and can't become markup", async () => {
  const { deps, uploads } = fake([claim]);
  await buildExports(deps);
  const page = uploads[0][1];
  assertStringIncludes(page, "&lt;/script&gt;&lt;b&gt;no_show&lt;/b&gt;");
  assertEquals(page.split("</script>").length, 2);
  assertEquals(inside(page).profile.job_title, "</script><b>no_show</b>");
  assertEquals(inside(page).payments[0].amount_paise, 39900);
});

Deno.test("what a member wrote that looks like a date stays as written", async () => {
  // Impossible dates and ones with more after them used to stop the whole copy.
  const written = ["2026-13-01T10:00", "2026-12-01T10:00 see you", "2026-02-30", "2026-12-01"];
  const { deps, uploads } = fake([claim], {
    data: () =>
      Promise.resolve({
        profile: { birth_date: "2026-13-45", job_title: "2026-13-01T10:00" },
        messages_you_sent: written.map((text) => ({ at: "2026-12-01T10:00:00.5+00:00", text })),
      }),
  });
  assertEquals(await buildExports(deps), { built: 1, failed: 0 });
  const page = uploads[0][1];
  for (const text of written) assertStringIncludes(page, `<dd>${text}</dd>`);
  assertStringIncludes(page, "<dt>Birth date</dt><dd>2026-13-45</dd>");
  assertStringIncludes(page, "1 Dec 2026, 3:30 pm");
});

Deno.test("our own codes are put in words, and nothing a member wrote is", async () => {
  const { deps, uploads } = fake([claim], {
    data: () =>
      Promise.resolve({
        notifications: [
          { kind: "action_needed", channel: "sms" },
          { kind: "intro_waiting", channel: "in_app" },
          { kind: "event_match", channel: "push" },
        ],
        waiting_list: { city: "Bengaluru", source: "organic" },
        data_requests: [
          { kind: "export", status: "processing" },
          { kind: "export", status: "this_copy" },
        ],
        dates: [{ your_feedback: { was_there: false, comment: "My train stopped." } }],
        payments: [{ status: "captured", refunds: [{ reason: "late_payment" }] }],
        messages_you_sent: [{ text: "action_needed" }],
      }),
  });
  await buildExports(deps);
  const page = uploads[0][1];
  for (
    const words of [
      "Something needed you",
      "Text message",
      "An introduction was waiting for you",
      "An introduction from an event",
      "You joined it yourself",
      "A copy of your data",
      "In progress",
      "Paid",
      "The payment arrived too late",
    ]
  ) {
    assertStringIncludes(page, `<dd>${words}</dd>`);
  }
  assertStringIncludes(page, "<dt>Were you there</dt><dd>No</dd>");
  assertStringIncludes(page, "<dd>This copy</dd>");
  for (const code of ["Action needed", "Intro waiting", "Event match", "Organic", "Processing"]) {
    assert(!page.includes(`<dd>${code}</dd>`), code);
  }
  assertStringIncludes(page, "<dd>action_needed</dd>");
  // The data for moving elsewhere is untouched.
  assertEquals(inside(page).notifications[0].kind, "action_needed");
});

Deno.test("a photo whose file is gone does not lose the rest", async () => {
  const { deps, uploads } = fake([claim], { photo: () => Promise.resolve(null) });
  assertEquals(await buildExports(deps), { built: 1, failed: 0 });
  assert(!uploads[0][1].includes("<img"));
});

Deno.test("one failure is recorded and the others are still built", async () => {
  const { deps, finished } = fake([{ ...claim, request_id: "bad" }, claim], {
    upload: (path) =>
      path.includes("bad") ? Promise.reject(new Error("storage is full")) : Promise.resolve(),
  });
  assertEquals(await buildExports(deps), { built: 1, failed: 1 });
  assertEquals(finished, [["bad", null, "storage is full"], ["r1", "u1/r1.html", null]]);
});
