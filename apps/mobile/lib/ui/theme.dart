import 'package:material_ui/material_ui.dart';

/// Placeholder theme. The design is being revised, so this is deliberately
/// plain: replace it with the new tokens (plan section 6) when they are final.
ThemeData milaTheme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF546E7A),
    brightness: brightness,
  ),
);
