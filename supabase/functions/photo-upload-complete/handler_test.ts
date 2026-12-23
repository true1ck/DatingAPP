import { assertEquals, assertRejects } from "@std/assert";
import { manualModerator } from "../_shared/moderation.ts";
import { handlePhoto, type PhotoDeps } from "./handler.ts";

const id = "550e8400-e29b-41d4-a716-446655440000";
// The smallest well-formed JPEG: start, one scan, end.
const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xda, 0x00, 0x02, 0x11, 0xff, 0xd9]);

function request(body: unknown = { photo_id: id, position: 0 }) {
  return new Request("http://local", { method: "POST", body: JSON.stringify(body) });
}

function fake(over: Partial<PhotoDeps> = {}) {
  const log: string[] = [];
  const deps: PhotoDeps = {
    requireUser: () => Promise.resolve("u"),
    consumeQuota: () => Promise.resolve(true),
    assertAllowed: () => Promise.resolve(),
    existing: () => Promise.resolve(null),
    findUpload: () => Promise.resolve(`u/${id}.jpg`),
    download: () => Promise.resolve(jpeg),
    store: (path) => {
      log.push(`store ${path}`);
      return Promise.resolve();
    },
    remove: (paths) => {
      log.push(`remove ${paths.join(" ")}`);
      return Promise.resolve();
    },
    loadSelfie: () => Promise.resolve(null),
    register: ({ path, check }) => {
      log.push(`register ${path} ${check.decision}`);
      return Promise.resolve({ replacedPath: "u/checked/old.jpg" });
    },
    moderator: manualModerator,
    ...over,
  };
  return { deps, log };
}

Deno.test("stores the checked copy before recording it, then clears leftovers", async () => {
  const { deps, log } = fake();
  const response = await handlePhoto(request(), deps);
  assertEquals(await response.json(), { moderation: "pending", reason: null });
  assertEquals(log, [
    `store u/checked/${id}.jpg`,
    `register u/checked/${id}.jpg pending`,
    `remove u/${id}.jpg u/checked/old.jpg`,
  ]);
});

Deno.test("a rejected photo is deleted and never recorded", async () => {
  const { deps, log } = fake({
    moderator: {
      check: () =>
        Promise.resolve({
          decision: "rejected",
          reason: "no_face",
          hasFace: false,
          matchesSelfie: null,
          labels: null,
        }),
    },
  });
  const response = await handlePhoto(request(), deps);
  assertEquals(await response.json(), { moderation: "rejected", reason: "no_face" });
  assertEquals(log, [`remove u/${id}.jpg`]);
});

Deno.test("a file that isn't a photo is refused", async () => {
  const { deps, log } = fake({ download: () => Promise.resolve(new Uint8Array([1, 2, 3])) });
  const response = await handlePhoto(request(), deps);
  assertEquals((await response.json()).reason, "unsupported_format");
  assertEquals(log, [`remove u/${id}.jpg`]);
});

Deno.test("if recording fails, the checked copy is removed", async () => {
  const { deps, log } = fake({ register: () => Promise.reject(new Error("db down")) });
  await assertRejects(() => handlePhoto(request(), deps), Error, "db down");
  assertEquals(log, [`store u/checked/${id}.jpg`, `remove u/checked/${id}.jpg`]);
});

Deno.test("bad input, a missing upload and the daily limit", async () => {
  const bad = [{ photo_id: "../x", position: 0 }, { photo_id: id, position: 9 }, {}];
  for (const body of bad) {
    await assertRejects(() => handlePhoto(request(body), fake().deps), Error, "position");
  }
  await assertRejects(
    () => handlePhoto(request(), fake({ findUpload: () => Promise.resolve(null) }).deps),
    Error,
    "Upload the photo first",
  );
  await assertRejects(
    () => handlePhoto(request(), fake({ consumeQuota: () => Promise.resolve(false) }).deps),
    Error,
    "tomorrow",
  );
});
