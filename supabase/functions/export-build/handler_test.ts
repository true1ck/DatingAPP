import { assert, assertEquals } from "@std/assert";
import { type BuildDeps, buildExports, type Claim } from "./handler.ts";

const claim: Claim = { request_id: "r1", user_id: "u1", base_url: "https://api.example" };

function fake(claims: Claim[], overrides: Partial<BuildDeps> = {}) {
  const uploads: [string, string][] = [];
  const finished: [string, string | null, string | null][] = [];
  const deps: BuildDeps = {
    claim: () => Promise.resolve(claims),
    data: () =>
      Promise.resolve({
        account: { id: "u1" },
        photos: [{ storage_path: "u1/checked/a.jpg", position: 0 }],
      }),
    signPhotos: (paths) =>
      Promise.resolve(paths.map((p) => `http://kong:8000/storage/v1/object/sign/photos/${p}?t=1`)),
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

Deno.test("writes one file in the member's folder, with links instead of paths", async () => {
  const { deps, uploads, finished } = fake([claim]);
  assertEquals(await buildExports(deps), { built: 1, failed: 0 });
  assertEquals(uploads[0][0], "u1/r1.json");
  const file = JSON.parse(uploads[0][1]);
  assertEquals(
    file.photos[0].download_link,
    "https://api.example/storage/v1/object/sign/photos/u1/checked/a.jpg?t=1",
  );
  assert(!("storage_path" in file.photos[0]));
  assertEquals(finished, [["r1", "u1/r1.json", null]]);
});

Deno.test("with no public address there are no links, and no internal ones", async () => {
  const { deps, uploads } = fake([{ ...claim, base_url: null }]);
  await buildExports(deps);
  assertEquals(JSON.parse(uploads[0][1]).photos[0].download_link, null);
  assert(!uploads[0][1].includes("kong"));
});

Deno.test("one failure is recorded and the others are still built", async () => {
  const { deps, finished } = fake([{ ...claim, request_id: "bad" }, claim], {
    upload: (path) =>
      path.includes("bad") ? Promise.reject(new Error("storage is full")) : Promise.resolve(),
  });
  assertEquals(await buildExports(deps), { built: 1, failed: 1 });
  assertEquals(finished, [["bad", null, "storage is full"], ["r1", "u1/r1.json", null]]);
});
