#!/usr/bin/env node
// Generates the Dart palette and the web CSS from tokens.json.
//
//   node packages/design-tokens/build.mjs          write both files
//   node packages/design-tokens/build.mjs --check  fail if a file is out of date
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');
const tokens = JSON.parse(readFileSync(join(here, 'tokens.json'), 'utf8'));

const outputs = {
  [join(root, 'apps/mobile/lib/ui/tokens/palette.g.dart')]: dart(tokens),
  [join(here, 'tokens.css')]: css(tokens),
};

const check = process.argv.includes('--check');
let stale = 0;
for (const [path, content] of Object.entries(outputs)) {
  if (!check) {
    writeFileSync(path, content);
    console.log(`wrote ${relative(root, path)}`);
    continue;
  }
  let current = '';
  try {
    current = readFileSync(path, 'utf8');
  } catch {
    // A missing file counts as out of date.
  }
  if (current !== content) {
    console.error(`${relative(root, path)} is out of date: run node packages/design-tokens/build.mjs`);
    stale += 1;
  }
}
process.exit(stale === 0 ? 0 : 1);

function argb(hex, opacity = 1) {
  const match = /^#([0-9a-fA-F]{6})$/.exec(hex);
  if (!match) throw new Error(`Not a #RRGGBB colour: ${hex}`);
  const alpha = Math.round(opacity * 255).toString(16).padStart(2, '0');
  return `0x${alpha}${match[1]}`.toUpperCase().replace('0X', '0x');
}

function themes(t) {
  const names = Object.keys(t.color.light);
  for (const [theme, colors] of Object.entries(t.color)) {
    const keys = Object.keys(colors);
    if (keys.join() !== names.join()) {
      throw new Error(`Theme "${theme}" must define ${names.join(', ')} in that order`);
    }
  }
  return Object.entries(t.color);
}

function dart(t) {
  const palettes = themes(t)
    .map(([theme, colors]) => {
      const fields = Object.entries(colors)
        .map(([name, hex]) => `    ${name}: Color(${argb(hex)}),`)
        .join('\n');
      return `  static const MilaColors ${theme} = MilaColors(\n${fields}\n  );`;
    })
    .join('\n\n');
  const numbers = (map) =>
    Object.entries(map)
      .map(([name, value]) => `  static const double ${name} = ${value};`)
      .join('\n');
  const { scrim } = t;
  return `// GENERATED FILE. Do not edit.
// Source: packages/design-tokens/tokens.json
// Regenerate: node packages/design-tokens/build.mjs

import 'dart:ui';

import 'package:mila/ui/tokens/colors.dart';

/// Colour sets for content screens (light, dark) and photo screens.
abstract final class MilaPalette {
${palettes}
}

/// The dark gradient under type on photos, and the sheet barrier.
abstract final class MilaScrimTokens {
  static const List<Color> photoBottom = [
${scrim.opacity.map((o) => `    Color(${argb(scrim.color, o)}),`).join('\n')}
  ];
  static const List<double> stops = [${scrim.stops.join(', ')}];

  /// The least shade behind white type: 4.5:1 even on a white picture.
  static const Color underText = Color(${argb(scrim.color, scrim.underText)});
  static const Color barrier = Color(${argb(scrim.color, scrim.barrierOpacity)});
}

abstract final class MilaSpace {
${numbers(t.space)}
}

abstract final class MilaScreenPadding {
${numbers(t.screenPadding)}
}

abstract final class MilaRadius {
${numbers(t.radius)}
}

abstract final class MilaFontFamilies {
${Object.entries(t.font)
  .map(([name, family]) => `  static const String ${name} = '${family}';`)
  .join('\n')}
}
`;
}

function css(t) {
  const kebab = (name) => name.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`);
  const block = (selector, lines) => `${selector} {\n${lines.map((line) => `  ${line}`).join('\n')}\n}\n`;
  const colors = (set) => Object.entries(set).map(([name, hex]) => `--mila-${kebab(name)}: ${hex};`);
  const byTheme = Object.fromEntries(themes(t));
  const shared = [
    ...Object.entries(t.space).map(([name, value]) => `--mila-space-${name.slice(1)}: ${value}px;`),
    ...Object.entries(t.radius).map(([name, value]) => `--mila-radius-${name}: ${value}px;`),
    ...Object.entries(t.font).map(([name, family]) => `--mila-font-${name}: '${family}';`),
  ];
  return `/* GENERATED FILE. Do not edit. Source: packages/design-tokens/tokens.json */
${block(':root', [...colors(byTheme.light), ...shared])}
@media (prefers-color-scheme: dark) {
${block(':root:not([data-theme="light"])', colors(byTheme.dark))}}

${block(':root[data-theme="dark"]', colors(byTheme.dark))}
${block('.mila-photo', colors(byTheme.photo))}`;
}
