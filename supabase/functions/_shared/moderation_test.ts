import { assertEquals } from "@std/assert";
import { automaticModerator, type FaceApi, type PhotoInput } from "./moderation.ts";

const api = (over: Partial<FaceApi> = {}): FaceApi => ({
  moderationLabels: () => Promise.resolve([]),
  faceCount: () => Promise.resolve(1),
  facesMatch: () => Promise.resolve(true),
  ...over,
});
const photo = (over: Partial<PhotoInput> = {}): PhotoInput => ({
  bytes: new Uint8Array(10),
  mime: "image/jpeg",
  position: 0,
  loadSelfie: () => Promise.resolve(new Uint8Array(3)),
  ...over,
});
const label = (name: string, confidence: number, parent = "") => ({
  moderationLabels: () => Promise.resolve([{ name, parent, confidence }]),
});
const run = async (a: FaceApi, p = photo()) => {
  const check = await automaticModerator(a).check(p);
  return [check.decision, check.reason];
};

Deno.test("a clear photo of the member is approved", async () => {
  assertEquals(await run(api()), ["approved", null]);
});

Deno.test("the first photo must show the member's face", async () => {
  assertEquals(await run(api({ faceCount: () => Promise.resolve(0) })), ["rejected", "no_face"]);
  assertEquals(await run(api({ facesMatch: () => Promise.resolve(false) })), [
    "rejected",
    "not_matching_selfie",
  ]);
});

Deno.test("later photos may have no face or other people", async () => {
  const later = photo({ position: 2 });
  assertEquals(await run(api({ faceCount: () => Promise.resolve(0) }), later), ["approved", null]);
  assertEquals(await run(api({ facesMatch: () => Promise.resolve(false) }), later), [
    "approved",
    null,
  ]);
});

Deno.test("explicit content is refused, doubtful content goes to a person", async () => {
  assertEquals(await run(api(label("Explicit Nudity", 97))), ["rejected", "inappropriate"]);
  assertEquals(await run(api(label("Explicit", 60))), ["pending", null]);
  assertEquals(await run(api(label("Weapons", 80, "Violence"))), ["pending", null]);
  assertEquals(await run(api(label("Non-Explicit Nudity of Intimate parts and Kissing", 99))), [
    "pending",
    null,
  ]);
  assertEquals(await run(api(label("Alcohol", 99))), ["approved", null]);
});

Deno.test("what can't be checked goes to a person", async () => {
  const noSelfie = photo({ loadSelfie: () => Promise.resolve(null) });
  assertEquals(await run(api(), noSelfie), ["pending", null]);
  assertEquals(await run(api(), photo({ mime: "image/webp" })), ["pending", null]);
});
