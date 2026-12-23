import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'devices.dart';

/// Sets the test window to [device].
void useDevice(
  WidgetTester tester,
  Device device, {
  double keyboard = 0,
  double pixelRatio = 1,
}) {
  FakeViewPadding padding({double top = 0, double bottom = 0}) =>
      FakeViewPadding(top: top * pixelRatio, bottom: bottom * pixelRatio);
  tester.view
    ..devicePixelRatio = pixelRatio
    ..physicalSize = device.size * pixelRatio
    ..padding = padding(
      top: device.top,
      bottom: keyboard > 0 ? 0 : device.bottom,
    )
    ..viewPadding = padding(top: device.top, bottom: device.bottom)
    ..viewInsets = padding(bottom: keyboard)
    // Display features are given in physical pixels.
    ..displayFeatures = [
      for (final feature in device.features)
        DisplayFeature(
          bounds: Rect.fromLTRB(
            feature.bounds.left * pixelRatio,
            feature.bounds.top * pixelRatio,
            feature.bounds.right * pixelRatio,
            feature.bounds.bottom * pixelRatio,
          ),
          type: feature.type,
          state: feature.state,
        ),
    ];
  addTearDown(tester.view.reset);
}

/// An app around [home] with the real themes.
Widget uiApp(
  Widget home, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
  bool reducedMotion = false,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: milaTheme(Brightness.light),
  darkTheme: milaTheme(Brightness.dark),
  themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(textScale),
      disableAnimations: reducedMotion,
    ),
    child: child!,
  ),
  home: home,
);

Future<void> pumpUi(
  WidgetTester tester,
  Widget home, {
  Device device = phone,
  Brightness brightness = Brightness.light,
  double textScale = 1,
  bool reducedMotion = false,
  double pixelRatio = 1,
}) async {
  useDevice(tester, device, pixelRatio: pixelRatio);
  await tester.pumpWidget(
    uiApp(
      home,
      brightness: brightness,
      textScale: textScale,
      reducedMotion: reducedMotion,
    ),
  );
  await settle(tester);
}

/// Lets entrances, fades and delays finish. Unlike pumpAndSettle it also
/// returns while a spinner is turning.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}
