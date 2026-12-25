import { assertEquals } from "@std/assert";
import { type BannedFacesDeps, handleBannedFaces, type Job } from "./handler.ts";

const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xda, 0x00, 0x02, 0x11, 0xff, 0xd9]);
const NO_FACE = new Uint8Array([0xff, 0xd8, 0xff, 0xda, 0x00, 0x02, 0x22, 0xff, 0xd9]);
const WEBP = new TextEncoder().encode("RIFF0000WEBPVP8 ");

const job = (over: Partial<Job> = {}): Job => ({
  id: "f1",
  forget: false,
  image_path: null,
  face_id: null,
  sources: [{ bucket: "selfies", path: "u/v.jpg" }],
  ...over,
});

function fake(jobs: Job[], files: Record<string, Uint8Array>, provider = true) {
  const calls: string[] = [];
  const note = (line: string) => {
    calls.push(line);
    return Promise.resolve();
  };
  const deps: BannedFacesDeps = {
    claim: (index) => {
      calls.push(`claim ${index}`);
      return Promise.resolve(jobs);
    },
    faces: provider
      ? {
        searchBanned: () => Promise.resolve([]),
        addBanned: (bytes, label) => Promise.resolve(bytes === NO_FACE ? null : `face-of-${label}`),
        removeBanned: (id) => note(`remove-face ${id}`),
      }
      : null,
    download: (bucket, path) => Promise.resolve(files[`${bucket}/${path}`] ?? null),
    store: (path) => note(`store ${path}`),
    remove: (path) => note(`remove ${path}`),
    kept: (id, path, faceId) => note(`kept ${id} ${path} ${faceId}`),
    failed: (id) => note(`failed ${id}`),
    forgotten: (id) => note(`forgotten ${id}`),
  };
  return { deps, calls };
}

Deno.test("a ban keeps the selfie and adds it to the banned faces", async () => {
  const t = fake([job()], { "selfies/u/v.jpg": JPEG });
  assertEquals(await handleBannedFaces(t.deps), { claimed: 1, done: 1 });
  assertEquals(t.calls, ["claim true", "store f1.jpg", "kept f1 f1.jpg face-of-f1"]);
});

Deno.test("a picture that is gone, unreadable or without a face is passed over", async () => {
  const sources = ["gone", "webp", "noface", "good"].map((path) => ({ bucket: "photos", path }));
  const t = fake([job({ sources })], {
    "photos/webp": WEBP,
    "photos/noface": NO_FACE,
    "photos/good": JPEG,
  });
  assertEquals(await handleBannedFaces(t.deps), { claimed: 1, done: 1 });
  assertEquals(t.calls.slice(1), ["store f1.jpg", "kept f1 f1.jpg face-of-f1"]);
});

Deno.test("with no face anywhere the picture is still kept for staff", async () => {
  const t = fake([job()], { "selfies/u/v.jpg": NO_FACE });
  await handleBannedFaces(t.deps);
  assertEquals(t.calls.slice(1), ["store f1.jpg", "kept f1 f1.jpg null"]);
});

Deno.test("without a provider it is only kept", async () => {
  const t = fake([job()], { "selfies/u/v.jpg": JPEG }, false);
  await handleBannedFaces(t.deps);
  assertEquals(t.calls, ["claim false", "store f1.jpg", "kept f1 f1.jpg null"]);
});

Deno.test("one kept before the provider is added to its set", async () => {
  const t = fake([job({ image_path: "f1.jpg", sources: [] })], { "banned-faces/f1.jpg": JPEG });
  await handleBannedFaces(t.deps);
  assertEquals(t.calls.slice(1), ["kept f1 null face-of-f1"]);
});

Deno.test("an unban takes the face out of the set and the bucket", async () => {
  const t = fake([job({ forget: true, image_path: "f1.jpg", face_id: "x" })], {});
  await handleBannedFaces(t.deps);
  assertEquals(t.calls.slice(1), ["remove-face x", "remove f1.jpg", "forgotten f1"]);
});

Deno.test("what fails is noted and the rest still done", async () => {
  const t = fake(
    [job({ sources: [] }), job({ id: "f2" })],
    { "selfies/u/v.jpg": JPEG },
  );
  assertEquals(await handleBannedFaces(t.deps), { claimed: 2, done: 1 });
  assertEquals(t.calls.slice(1), ["failed f1", "store f2.jpg", "kept f2 f2.jpg face-of-f2"]);
});
