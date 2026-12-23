/** A link as a QR code: drawn on the page as SVG, downloaded as a PNG. */
import { crc32, deflateSync } from "node:zlib";
import qrcode from "qrcode-generator";

/** Dark squares, row by row. */
export function qrModules(text: string): boolean[][] {
  // Version chosen to fit; "M" survives a smudged print.
  const code = qrcode(0, "M");
  code.addData(text);
  code.make();
  const size = code.getModuleCount();
  return Array.from({ length: size }, (_, row) =>
    Array.from({ length: size }, (_, col) => code.isDark(row, col)),
  );
}

/** The four light squares a scanner needs around the code. */
export const QUIET = 4;

/** An SVG path drawing the dark squares, one unit each, inside the quiet zone. */
export function qrPath(modules: boolean[][]): string {
  return modules
    .flatMap((row, y) => row.map((dark, x) => (dark ? `M${x + QUIET} ${y + QUIET}h1v1h-1z` : "")))
    .join("");
}

function chunk(type: string, data: Buffer): Buffer {
  const head = Buffer.alloc(8);
  head.writeUInt32BE(data.length, 0);
  head.write(type, 4, "latin1");
  const sum = Buffer.alloc(4);
  sum.writeUInt32BE(crc32(data, crc32(head.subarray(4))), 0);
  return Buffer.concat([head, data, sum]);
}

/** A grey PNG, `scale` pixels to a square. */
export function qrPng(modules: boolean[][], scale = 12): Buffer {
  const side = (modules.length + 2 * QUIET) * scale;
  const rows = Buffer.alloc(side * (side + 1), 255);
  for (let y = 0; y < side; y++) {
    const at = y * (side + 1);
    rows[at] = 0; // no filter
    const line = modules[Math.floor(y / scale) - QUIET];
    if (!line) continue;
    for (let x = 0; x < side; x++) {
      if (line[Math.floor(x / scale) - QUIET]) rows[at + 1 + x] = 0;
    }
  }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(side, 0);
  header.writeUInt32BE(side, 4);
  header[8] = 8; // bits per sample; colour type 0 is grey
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", header),
    chunk("IDAT", deflateSync(rows)),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}
