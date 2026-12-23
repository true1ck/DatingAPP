import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

const Map<String, MilaColors> _themes = {
  'light': MilaPalette.light,
  'dark': MilaPalette.dark,
  'photo': MilaPalette.photo,
};

Map<String, Color> _fields(MilaColors c) => {
  'paper': c.paper,
  'soft': c.soft,
  'ink': c.ink,
  'ink2': c.ink2,
  'ink3': c.ink3,
  'hairline': c.hairline,
  'fieldLine': c.fieldLine,
  'chipLine': c.chipLine,
  'accent': c.accent,
  'onAccent': c.onAccent,
  'accentText': c.accentText,
  'danger': c.danger,
  'onDanger': c.onDanger,
};

/// WCAG 2 contrast ratio of two opaque colours.
double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  final tokens = jsonDecode(
    File('../../packages/design-tokens/tokens.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  group('tokens.json', () {
    test('is what the Dart palette was generated from', () {
      final colors = tokens['color'] as Map<String, dynamic>;
      expect(colors.keys, _themes.keys);
      for (final MapEntry(key: name, value: palette) in _themes.entries) {
        final expected = (colors[name] as Map<String, dynamic>).map(
          (key, hex) => MapEntry(
            key,
            Color(
              0xFF000000 | int.parse((hex as String).substring(1), radix: 16),
            ),
          ),
        );
        expect(_fields(palette), expected, reason: name);
      }
    });

    test('names the radius, spacing and fonts the app uses', () {
      final radius = tokens['radius'] as Map<String, dynamic>;
      expect(MilaRadius.button, radius['button']);
      expect(MilaRadius.sheet, radius['sheet']);
      expect(MilaRadius.chip, radius['chip']);
      final space = tokens['space'] as Map<String, dynamic>;
      expect(MilaSpace.x6, space['x6']);
      final font = tokens['font'] as Map<String, dynamic>;
      expect(MilaFontFamilies.serif, font['serif']);
      expect(MilaFontFamilies.sans, font['sans']);
    });

    test('is also what the web CSS was generated from', () {
      final css = File('../../packages/design-tokens/tokens.css')
          .readAsStringSync();
      final light =
          (tokens['color'] as Map<String, dynamic>)['light']
              as Map<String, dynamic>;
      expect(css, contains('--mila-ink2: ${light['ink2']};'));
      expect(css, contains('--mila-accent-text: ${light['accentText']};'));
      expect(css, contains('prefers-color-scheme: dark'));
    });
  });

  group('contrast', () {
    for (final MapEntry(key: name, value: c) in _themes.entries) {
      test('$name: text reaches 4.5:1', () {
        final pairs = {
          'ink on paper': (c.ink, c.paper),
          'ink on soft': (c.ink, c.soft),
          'ink2 on paper': (c.ink2, c.paper),
          'ink2 on soft': (c.ink2, c.soft),
          'accentText on paper': (c.accentText, c.paper),
          'accentText on soft': (c.accentText, c.soft),
          'danger on paper': (c.danger, c.paper),
          'onAccent on accent': (c.onAccent, c.accent),
          'onDanger on danger': (c.onDanger, c.danger),
          'paper on ink': (c.paper, c.ink),
        };
        for (final MapEntry(key: pair, value: (fg, bg)) in pairs.entries) {
          expect(
            _contrast(fg, bg),
            greaterThanOrEqualTo(4.5),
            reason: '$name: $pair',
          );
        }
      });

      test('$name: control edges and marks reach 3:1', () {
        final pairs = {
          'field underline': (c.fieldLine, c.paper),
          'outline button': (c.ink, c.paper),
          'accent mark': (c.accent, c.paper),
        };
        for (final MapEntry(key: pair, value: (fg, bg)) in pairs.entries) {
          expect(
            _contrast(fg, bg),
            greaterThanOrEqualTo(3),
            reason: '$name: $pair',
          );
        }
      });
    }

    test('white type on a shaded white picture reaches 4.5:1', () {
      final shaded = Color.alphaBlend(
        MilaScrimTokens.underText,
        MilaPalette.photo.ink,
      );
      expect(
        _contrast(MilaPalette.photo.ink, shaded),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('theme', () {
    test('colours interpolate, so switching theme animates', () {
      final half = MilaPalette.light.lerp(MilaPalette.dark, 0.5);
      expect(
        half.paper,
        Color.lerp(MilaPalette.light.paper, MilaPalette.dark.paper, 0.5),
      );
      expect(half.paper, isNot(MilaPalette.light.paper));
      expect(MilaPalette.light.lerp(null, 0.5), MilaPalette.light);
      expect(
        MilaPalette.light.copyWith(ink: MilaPalette.dark.ink).ink,
        MilaPalette.dark.ink,
      );
    });

    test('each theme carries its own colours', () {
      expect(
        milaTheme(Brightness.light).extension<MilaColors>(),
        MilaPalette.light,
      );
      expect(
        milaTheme(Brightness.dark).extension<MilaColors>(),
        MilaPalette.dark,
      );
      expect(photoTheme().extension<MilaColors>(), MilaPalette.photo);
      expect(photoTheme().brightness, Brightness.dark);
    });

    testWidgets('small windows get the smaller type and padding', (
      tester,
    ) async {
      late double display;
      late double padding;
      Future<void> at(Size size) => tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size),
          child: Builder(
            builder: (context) {
              display = context.type.displayXL.fontSize!;
              padding = context.screenPadding;
              return const SizedBox();
            },
          ),
        ),
      );
      await at(const Size(390, 844));
      expect((display, padding), (56, 24));
      await at(const Size(320, 700));
      expect((display, padding), (44, 16));
      await at(const Size(390, 600));
      expect(display, 44);
    });

    test('the bundled fonts carry their licences', () async {
      registerMilaLicenses();
      TestWidgetsFlutterBinding.ensureInitialized();
      final packages = <String>[];
      await for (final entry in LicenseRegistry.licenses) {
        final text = entry.paragraphs.map((p) => p.text).join(' ');
        if (text.contains('SIL OPEN FONT LICENSE')) {
          packages.addAll(entry.packages);
        }
      }
      expect(packages, containsAll(['Geist', 'Instrument Serif']));
    });
  });
}
