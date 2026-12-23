// GENERATED FILE. Do not edit.
// Source: packages/design-tokens/tokens.json
// Regenerate: node packages/design-tokens/build.mjs

import 'dart:ui';

import 'package:mila/ui/tokens/colors.dart';

/// Colour sets for content screens (light, dark) and photo screens.
abstract final class MilaPalette {
  static const MilaColors light = MilaColors(
    paper: Color(0xFFFFFFFF),
    soft: Color(0xFFF4F4F2),
    ink: Color(0xFF0A0A0A),
    ink2: Color(0xFF6B6B6B),
    ink3: Color(0xFF9A9A9A),
    hairline: Color(0xFFE9E9E6),
    fieldLine: Color(0xFF8A8A86),
    chipLine: Color(0xFFDCDCD8),
    accent: Color(0xFFFF4D2E),
    onAccent: Color(0xFF0A0A0A),
    accentText: Color(0xFFC4361A),
    danger: Color(0xFFB42335),
    onDanger: Color(0xFFFFFFFF),
  );

  static const MilaColors dark = MilaColors(
    paper: Color(0xFF0F0F0F),
    soft: Color(0xFF1B1B1A),
    ink: Color(0xFFF6F6F4),
    ink2: Color(0xFFA8A8A5),
    ink3: Color(0xFF6F6F6C),
    hairline: Color(0xFF2A2A29),
    fieldLine: Color(0xFF7A7A78),
    chipLine: Color(0xFF3A3A38),
    accent: Color(0xFFFF4D2E),
    onAccent: Color(0xFF0A0A0A),
    accentText: Color(0xFFFF8066),
    danger: Color(0xFFFF7A86),
    onDanger: Color(0xFF0A0A0A),
  );

  static const MilaColors photo = MilaColors(
    paper: Color(0xFF0A0A0A),
    soft: Color(0xFF1B1B1A),
    ink: Color(0xFFFFFFFF),
    ink2: Color(0xFFBDBDBD),
    ink3: Color(0xFF7A7A78),
    hairline: Color(0xFF262626),
    fieldLine: Color(0xFF7A7A78),
    chipLine: Color(0xFF3A3A38),
    accent: Color(0xFFFF4D2E),
    onAccent: Color(0xFF0A0A0A),
    accentText: Color(0xFFFF8066),
    danger: Color(0xFFFF7A86),
    onDanger: Color(0xFF0A0A0A),
  );
}

/// The dark gradient under type on photos, and the sheet barrier.
abstract final class MilaScrimTokens {
  static const List<Color> photoBottom = [
    Color(0x000A0A0A),
    Color(0x8C0A0A0A),
    Color(0xEB0A0A0A),
  ];
  static const List<double> stops = [0, 0.45, 1];

  /// The least shade behind white type: 4.5:1 even on a white picture.
  static const Color underText = Color(0x940A0A0A);
  static const Color barrier = Color(0x730A0A0A);
}

abstract final class MilaSpace {
  static const double x1 = 4;
  static const double x2 = 8;
  static const double x3 = 12;
  static const double x4 = 16;
  static const double x5 = 20;
  static const double x6 = 24;
  static const double x8 = 32;
  static const double x10 = 40;
  static const double x14 = 56;
}

abstract final class MilaScreenPadding {
  static const double normal = 24;
  static const double small = 16;
}

abstract final class MilaRadius {
  static const double photo = 0;
  static const double thumb = 4;
  static const double chip = 9;
  static const double button = 12;
  static const double sheet = 22;
  static const double pill = 999;
}

abstract final class MilaFontFamilies {
  static const String serif = 'Instrument Serif';
  static const String sans = 'Geist';
}
