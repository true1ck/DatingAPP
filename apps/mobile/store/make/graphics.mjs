// Google Play's 512 px icon and 1024 x 500 feature graphic, from the app's mark.
//
//   node apps/mobile/store/make/graphics.mjs
//
// STORE_NAME sets the name on the feature graphic, once the final one is chosen.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const at = (path) => fileURLToPath(new URL(path, import.meta.url));
const name = process.env.STORE_NAME || "Mila";
const mark = readFileSync(at("../../tool/brand/mark.svg"), "utf8");
// The drawing inside the mark's 108 unit square; it is 59 units wide.
const drawing = mark.slice(mark.indexOf(">", mark.indexOf("<svg")) + 1, mark.lastIndexOf("</svg>"));
const font = (file) => readFileSync(at(`../../assets/fonts/${file}`)).toString("base64");

/** The mark centred on black, `share` of the width of a `size` square. */
function icon(size, share) {
  const view = 59 / share;
  const start = 54 - view / 2;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="${start} ${start} ${view} ${view}">
    <rect x="${start}" y="${start}" width="${view}" height="${view}" fill="#0A0A0A"/>${drawing}</svg>`;
}

const feature = `<!doctype html><style>
  @font-face { font-family: Serif; font-style: italic; src: url(data:font/ttf;base64,${font("InstrumentSerif-Italic.ttf")}); }
  @font-face { font-family: Sans; src: url(data:font/ttf;base64,${font("Geist-Variable.ttf")}); }
  body { margin: 0; width: 1024px; height: 500px; background: #0a0a0a; overflow: hidden; display: flex;
    align-items: center; justify-content: center; gap: 56px; }
  svg { width: 330px; height: 204px; flex: none; }
  h1 { margin: 0; color: #fff; font: italic 400 168px/0.9 Serif, serif; }
  p { margin: 22px 0 0; max-width: 420px; color: #bdbdbd; font: 400 29px/1.35 Sans, sans-serif; }
  </style>
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="23 34 62 40">${drawing}</svg>
  <div><h1>${name.toLowerCase()}</h1><p>One or two people a week, worth meeting.</p></div>`;

mkdirSync(at("../graphics/"), { recursive: true });
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1024, height: 500 }, deviceScaleFactor: 1 });

// Play wants the icon as a 32-bit PNG: a canvas keeps the alpha channel.
const data = await page.evaluate(async (svg) => {
  const url = URL.createObjectURL(new Blob([svg], { type: "image/svg+xml" }));
  const image = new Image();
  image.src = url;
  await image.decode();
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 512;
  canvas.getContext("2d").drawImage(image, 0, 0);
  return canvas.toDataURL("image/png").split(",")[1];
}, icon(512, 0.64));
writeFileSync(at("../graphics/play-icon-512.png"), Buffer.from(data, "base64"));

// And the feature graphic without one: a screenshot of an opaque page.
await page.setContent(feature);
await page.evaluate(() => document.fonts.ready);
await page.screenshot({ path: at("../graphics/play-feature-graphic.png") });
await browser.close();
console.log("apps/mobile/store/graphics/");
