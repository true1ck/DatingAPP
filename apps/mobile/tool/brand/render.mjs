// Renders every PNG and WebP of the brand from mark.svg and welcome.svg.
//
//   npm ci                      # at the repository root, for Playwright
//   node apps/mobile/tool/brand/render.mjs
//
// Android's vector icons and splash mark are written by hand in
// android/app/src/main/res/drawable/ with the geometry of mark.svg.
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)('playwright');

const brand = path.dirname(fileURLToPath(import.meta.url));
const app = path.resolve(brand, '../..');

const BLACK = '#0A0A0A';
const mark = await readFile(path.join(brand, 'mark.svg'), 'utf8');
const welcome = await readFile(path.join(brand, 'welcome.svg'), 'utf8');

// The mark's drawing inside its 108 unit square, without the <svg> wrapper.
const drawing = mark.slice(mark.indexOf('>', mark.indexOf('<svg')) + 1, mark.lastIndexOf('</svg>'));
// The mark is 59 of the 108 units wide.
const MARK_WIDTH = 59;

/**
 * A square icon of `size` pixels.
 * @param share   width of the mark as a share of the icon
 * @param shape   'full' square, 'round' rounded square with a margin, or 'none'
 */
function icon(size, { share, shape = 'full', ring = '#FFFFFF', lens = '#FF4D2E' }) {
  const view = MARK_WIDTH / share;
  const start = 54 - view / 2;
  const inner = drawing.replace('#FF4D2E', lens).replaceAll('#FFFFFF', ring);
  let ground = '';
  if (shape === 'full') {
    ground = `<rect x="${start}" y="${start}" width="${view}" height="${view}" fill="${BLACK}"/>`;
  } else if (shape === 'round') {
    const margin = view / 24;
    const side = view - 2 * margin;
    ground = `<rect x="${start + margin}" y="${start + margin}" width="${side}" height="${side}" rx="${side * 0.22}" fill="${BLACK}"/>`;
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="${start} ${start} ${view} ${view}">${ground}${inner}</svg>`;
}

const browser = await chromium.launch();
const page = await browser.newPage({ deviceScaleFactor: 1 });

/** Draws `svg` on a canvas and returns the encoded image. */
async function encode(svg, width, height, type, quality, opaque) {
  const data = await page.evaluate(
    async ({ svg, width, height, type, quality, opaque }) => {
      const url = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
      const image = new Image();
      image.src = url;
      await image.decode();
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext('2d', { alpha: !opaque });
      context.drawImage(image, 0, 0, width, height);
      URL.revokeObjectURL(url);
      return canvas.toDataURL(type, quality).split(',')[1];
    },
    { svg, width, height, type, quality, opaque },
  );
  return Buffer.from(data, 'base64');
}

/** A PNG screenshot: opaque pages give a PNG with no alpha channel. */
async function png(file, size, svg, { transparent = false } = {}) {
  await page.setViewportSize({ width: size, height: size });
  await page.setContent(`<html><body style="margin:0">${svg}</body></html>`);
  const target = path.join(app, file);
  await mkdir(path.dirname(target), { recursive: true });
  await page.screenshot({ path: target, omitBackground: transparent });
  console.log(file);
}

// Android launchers before version 8.
for (const [density, size] of [['mdpi', 48], ['hdpi', 72], ['xhdpi', 96], ['xxhdpi', 144], ['xxxhdpi', 192]]) {
  await png(`android/app/src/main/res/mipmap-${density}/ic_launcher.png`, size,
    icon(size, { share: 0.64, shape: 'round' }), { transparent: true });
}

// iOS: one 1024 pixel icon in three appearances. The store refuses
// transparency in the first.
const ios = 'ios/Runner/Assets.xcassets';
await png(`${ios}/AppIcon.appiconset/icon-1024.png`, 1024, icon(1024, { share: 0.64 }));
await png(`${ios}/AppIcon.appiconset/icon-1024-dark.png`, 1024,
  icon(1024, { share: 0.64, shape: 'none' }), { transparent: true });
await png(`${ios}/AppIcon.appiconset/icon-1024-tinted.png`, 1024,
  icon(1024, { share: 0.64, shape: 'none', lens: '#8E8E8E' }), { transparent: true });
for (const [suffix, size] of [['', 168], ['@2x', 336], ['@3x', 504]]) {
  await png(`${ios}/LaunchImage.imageset/LaunchImage${suffix}.png`, size,
    icon(size, { share: 144 / 168, shape: 'none' }), { transparent: true });
}

// Web. Maskable icons keep the mark inside the middle 80 %.
await png('web/favicon.png', 32, icon(32, { share: 0.82, shape: 'round' }), { transparent: true });
await png('web/icons/apple-touch-icon.png', 180, icon(180, { share: 0.64 }));
for (const size of [192, 512]) {
  await png(`web/icons/Icon-${size}.png`, size, icon(size, { share: 0.66, shape: 'round' }), { transparent: true });
  await png(`web/icons/Icon-maskable-${size}.png`, size, icon(size, { share: 0.56 }));
}

// The welcome screen's picture. The owner may replace it with a licensed
// photograph at the same path.
await page.setContent('<html><body></body></html>');
await mkdir(path.join(app, 'assets/brand'), { recursive: true });
await writeFile(path.join(app, 'assets/brand/welcome.webp'),
  await encode(welcome, 1440, 2400, 'image/webp', 0.8, true));
console.log('assets/brand/welcome.webp');

await browser.close();
