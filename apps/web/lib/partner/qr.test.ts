import assert from "node:assert/strict";
import { test } from "node:test";
import { inflateSync } from "node:zlib";
import jsQR from "jsqr";
import { QUIET, qrModules, qrPath, qrPng } from "./qr.ts";

const link = "https://mila.example/p/RUNCLUB";

/** The grey pixels of one of our PNGs, as the RGBA jsQR reads. */
function pixels(png: Buffer) {
  const side = png.readUInt32BE(16);
  const idat = png.indexOf("IDAT");
  const rows = inflateSync(png.subarray(idat + 4, idat + 4 + png.readUInt32BE(idat - 4)));
  const data = new Uint8ClampedArray(side * side * 4);
  for (let y = 0; y < side; y++) {
    for (let x = 0; x < side; x++) {
      const grey = rows[y * (side + 1) + 1 + x]!;
      data.set([grey, grey, grey, 255], (y * side + x) * 4);
    }
  }
  return { data, side };
}

test("the downloaded picture reads back as the link", () => {
  const png = qrPng(qrModules(link), 6);
  assert.equal(png.subarray(1, 4).toString(), "PNG");
  const { data, side } = pixels(png);
  assert.equal(jsQR(data, side, side)?.data, link);
});

test("the drawing has a square for each dark module, inside the quiet zone", () => {
  const modules = qrModules(link);
  const dark = modules.flat().filter(Boolean).length;
  const path = qrPath(modules);
  assert.equal(path.split("M").length - 1, dark);
  // The finder pattern starts at the first module.
  assert.ok(path.startsWith(`M${QUIET} ${QUIET}h1`));
});
