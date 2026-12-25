/// What the tests of the screens before membership share.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/domain/onboarding.dart';

import '../support/app.dart';
import '../support/devices.dart';
import '../support/json.dart';

Onboarding onboardingAt(String state, String next) =>
    Onboarding.fromJson(onboardingJson(state, next));

/// A signed-in person at [next] in onboarding.
TestApp appAt(String state, String next) =>
    TestApp.member()..onboarding.current = onboardingAt(state, next);

/// The settings with the notice version this build has the words for.
PublicConfig configWith({
  String notice = 'v2',
  String verification = 'manual',
  Map<String, Object?> handling = const {},
}) => PublicConfig.fromJson({
  ...configJson(),
  'consent_notice_version': notice,
  'notice_words_version': notice,
  'data_handling': {...handlingJson(), ...handling},
  'verification_mode': verification,
});

Future<void> goTo(WidgetTester tester, TestApp app, String path) async {
  app.router.go(path);
  await tester.pumpAndSettle();
}

/// Scrolls [finder] into view, then taps it.
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

const List<Device> layoutDevices = [
  Devices.small,
  Devices.phone,
  Devices.landscape,
  Devices.short,
];

/// Opens [path] on the awkward screens at twice the text size. Anything that
/// overflows fails the test.
void fitsEverywhere(String what, TestApp Function() make, {String? path}) {
  group('$what fits', () {
    for (final device in [...layoutDevices, Devices.foldFlat, Devices.hinge]) {
      testWidgets('$device, at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = make();
        await app.pump(tester, on: device);
        if (path != null) await goTo(tester, app, path);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
