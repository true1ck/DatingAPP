// Removes location and camera metadata from uploads before anyone else can see
// them. Phones often record GPS coordinates in photos.

export type PhotoMime = "image/jpeg" | "image/webp";

const ascii = (bytes: Uint8Array, start: number, length: number) =>
  String.fromCharCode(...bytes.subarray(start, start + length));

export function sniff(bytes: Uint8Array): PhotoMime | null {
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return "image/jpeg";
  if (ascii(bytes, 0, 4) === "RIFF" && ascii(bytes, 8, 4) === "WEBP") return "image/webp";
  return null;
}

/** Throws when the file is not a well-formed image of that type. */
export function stripMetadata(bytes: Uint8Array, mime: PhotoMime): Uint8Array<ArrayBuffer> {
  return mime === "image/jpeg" ? stripJpeg(bytes) : stripWebp(bytes);
}

function concat(parts: Uint8Array[]): Uint8Array<ArrayBuffer> {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

// The one EXIF field worth keeping: without it portrait photos show sideways.
function orientationOf(segment: Uint8Array): number | null {
  if (ascii(segment, 4, 6) !== "Exif\0\0") return null;
  const tiff = new DataView(segment.buffer, segment.byteOffset + 10, segment.length - 10);
  const little = tiff.getUint16(0) === 0x4949;
  const ifd = tiff.getUint32(4, little);
  const entries = tiff.getUint16(ifd, little);
  for (let i = 0; i < entries; i++) {
    const entry = ifd + 2 + i * 12;
    if (tiff.getUint16(entry, little) === 0x0112) return tiff.getUint16(entry + 8, little);
  }
  return null;
}

function orientationSegment(value: number): Uint8Array {
  // APP1, "Exif", big-endian TIFF header and a single-entry directory.
  // deno-fmt-ignore
  return new Uint8Array([
    0xff, 0xe1, 0x00, 0x22, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00,
    0x4d, 0x4d, 0x00, 0x2a, 0x00, 0x00, 0x00, 0x08,
    0x00, 0x01,
    0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, value, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00,
  ]);
}

function stripJpeg(bytes: Uint8Array): Uint8Array<ArrayBuffer> {
  const parts: Uint8Array[] = [bytes.subarray(0, 2)];
  let orientation: number | null = null;
  let i = 2;
  while (i + 1 < bytes.length) {
    if (bytes[i] !== 0xff) throw new Error("bad jpeg marker");
    const marker = bytes[i + 1];
    if (marker === 0xff) { // fill byte
      i += 1;
      continue;
    }
    if (marker === 0xd9) { // end of image: anything appended after it is dropped
      parts.push(bytes.subarray(i, i + 2));
      if (orientation && orientation > 1 && orientation <= 8) {
        parts.splice(1, 0, orientationSegment(orientation));
      }
      return concat(parts);
    }
    const length = (bytes[i + 2] << 8) | bytes[i + 3];
    let end = i + 2 + length;
    if (length < 2 || end > bytes.length) throw new Error("bad jpeg segment");
    const segment = bytes.subarray(i, end);

    if (marker === 0xda) { // scan: its data runs to the next real marker
      while (end + 1 < bytes.length) {
        const next = bytes[end + 1];
        if (bytes[end] === 0xff && next !== 0x00 && !(next >= 0xd0 && next <= 0xd7)) break;
        end += 1;
      }
      parts.push(bytes.subarray(i, end));
    } else if (marker === 0xe1) {
      orientation ??= orientationOf(segment);
    } else if (
      marker !== 0xed && marker !== 0xfe && // IPTC, comments
      !(marker === 0xe2 && ascii(segment, 4, 4) === "MPF\0") // extra embedded images
    ) {
      parts.push(segment);
    }
    i = end;
  }
  throw new Error("jpeg ends early");
}

function stripWebp(bytes: Uint8Array): Uint8Array<ArrayBuffer> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const total = 8 + view.getUint32(4, true);
  if (total > bytes.length) throw new Error("webp ends early");

  const chunks: Uint8Array[] = [];
  for (let i = 12; i + 8 <= total;) {
    const type = ascii(bytes, i, 4);
    const size = view.getUint32(i + 4, true);
    const end = i + 8 + size + (size % 2);
    if (i + 8 + size > total) throw new Error("bad webp chunk");
    if (type !== "EXIF" && type !== "XMP ") {
      const chunk = bytes.slice(i, Math.min(end, total));
      if (type === "VP8X") chunk[8] &= ~(0x08 | 0x04); // "has EXIF" and "has XMP" flags
      chunks.push(chunk);
    }
    i = end;
  }

  const body = concat(chunks);
  const header = bytes.slice(0, 12);
  new DataView(header.buffer).setUint32(4, 4 + body.length, true);
  return concat([header, body]);
}
