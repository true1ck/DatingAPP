import { assert, assertEquals, assertThrows } from "@std/assert";
import { sniff, stripMetadata } from "./image.ts";

const enc = new TextEncoder();
const bytes = (...parts: (number[] | string | Uint8Array)[]) => {
  const chunks = parts.map((p) =>
    typeof p === "string" ? enc.encode(p) : p instanceof Uint8Array ? p : new Uint8Array(p)
  );
  return new Uint8Array(chunks.flatMap((c) => [...c]));
};
const segment = (marker: number, payload: Uint8Array) =>
  bytes([0xff, marker, (payload.length + 2) >> 8, (payload.length + 2) & 0xff], payload);
const contains = (haystack: Uint8Array, needle: string) =>
  new TextDecoder("latin1").decode(haystack).includes(needle);

// Little-endian EXIF with orientation 6 followed by text standing in for GPS tags.
const exif = bytes(
  "Exif\0\0",
  [0x49, 0x49, 0x2a, 0x00, 8, 0, 0, 0, 1, 0],
  [0x12, 0x01, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0],
  [0, 0, 0, 0],
  "SECRET-GPS",
);

const jpeg = bytes(
  [0xff, 0xd8],
  segment(0xe0, bytes("JFIF\0")),
  segment(0xe1, exif),
  segment(0xe1, bytes("http://ns.adobe.com/xap/1.0/\0SECRET-XMP")),
  segment(0xe2, bytes("MPF\0SECRET-MPF")),
  segment(0xe2, bytes("ICC_PROFILE\0keep-me")),
  segment(0xfe, bytes("SECRET-COMMENT")),
  segment(0xdb, bytes([0, 1, 2, 3])),
  segment(0xda, bytes([1, 1, 0, 0, 63, 0])),
  [0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56], // scan data with a stuffed byte and a restart
  segment(0xc4, bytes([0, 0xff, 0xd9])), // a later table that happens to contain FF D9
  segment(0xda, bytes([1, 1, 0, 0, 63, 0])),
  [0x78, 0x9a],
  [0xff, 0xd9],
  "SECRET-TRAILER",
);

Deno.test("a JPEG loses location and comments but keeps its picture and orientation", () => {
  assertEquals(sniff(jpeg), "image/jpeg");
  const clean = stripMetadata(jpeg, "image/jpeg");
  assert(!contains(clean, "SECRET"));
  assert(contains(clean, "keep-me") && contains(clean, "JFIF"));
  assertEquals([...clean.slice(-4)], [0x78, 0x9a, 0xff, 0xd9]);
  // The replacement EXIF block holds only orientation 6.
  assertEquals([...clean.slice(2, 8)], [0xff, 0xe1, 0x00, 0x22, 0x45, 0x78]);
  assertEquals(clean[31], 6);
  // Running it again changes nothing.
  assertEquals(stripMetadata(clean, "image/jpeg"), clean);
});

Deno.test("a truncated JPEG is refused", () => {
  assertThrows(() => stripMetadata(jpeg.slice(0, 40), "image/jpeg"));
});

const chunk = (type: string, data: Uint8Array) =>
  bytes(type, [data.length, 0, 0, 0], data, data.length % 2 ? [0] : []);

Deno.test("a WebP loses EXIF and XMP and its size is rewritten", () => {
  const body = bytes(
    chunk("VP8X", bytes([0x2c, 0, 0, 0, 0, 0, 0, 0, 0, 0])),
    chunk("VP8 ", bytes("pixels")),
    chunk("EXIF", bytes("SECRET-GPS")),
    chunk("XMP ", bytes("SECRET-XMP")),
  );
  const webp = bytes("RIFF", [body.length + 4, 0, 0, 0], "WEBP", body);
  assertEquals(sniff(webp), "image/webp");

  const clean = stripMetadata(webp, "image/webp");
  assert(!contains(clean, "SECRET"));
  assert(contains(clean, "pixels"));
  assertEquals(new DataView(clean.buffer).getUint32(4, true), clean.length - 8);
  assertEquals(clean[20], 0x20); // ICC flag stays; EXIF and XMP flags are cleared
});

Deno.test("other formats are not recognised", () => {
  assertEquals(sniff(bytes([0, 0, 0, 24], "ftypheic")), null);
  assertEquals(sniff(bytes("GIF89a")), null);
});
