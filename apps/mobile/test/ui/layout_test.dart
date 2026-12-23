import 'dart:async';
import 'dart:ui' show DisplayFeatureState;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/devices.dart';
import 'support/harness.dart';
import 'support/hinge.dart';
import 'support/screens.dart';

final Map<String, Widget Function()> _screens = {
  'welcome': welcomeScreen,
  'reveal': revealScreen,
  'intros': introsScreen,
  'today': todayScreen,
  'profile': profileScreen,
  'dates': datesScreen,
  'events': eventsScreen,
  'waitlist': waitlistScreen,
  'verify': verifyScreen,
  'preferences': preferencesScreen,
  'interview': interviewScreen,
  'sign_in': () => signInScreen(
    phone: TextEditingController(text: '98450 12345'),
    code: TextEditingController(text: '482'),
  ),
  'you': youScreen,
};

final Map<String, Widget Function()> _sheets = {
  'yes': yesSheet,
  'pass': passSheet,
  'report': reportSheet,
};

/// The strip no words or controls may cross, if the device has one.
Rect? _hinge(Device device) {
  for (final feature in device.features) {
    if (feature.bounds.shortestSide > 0 ||
        feature.state == DisplayFeatureState.postureHalfOpened) {
      return feature.bounds;
    }
  }
  return null;
}

void main() {
  for (final device in allDevices) {
    group('$device', () {
      for (final MapEntry(key: name, value: screen) in _screens.entries) {
        for (final scale in const [1.0, 2.0]) {
          testWidgets('$name lays out at ${scale}x text', (tester) async {
            await pumpUi(tester, screen(), device: device, textScale: scale);
            expect(tester.takeException(), isNull);
            if (_hinge(device) case final hinge?) {
              expect(crossing(tester, hinge), isEmpty);
            }
          });
        }
      }

      for (final MapEntry(key: name, value: sheet) in _sheets.entries) {
        for (final scale in const [1.0, 2.0]) {
          testWidgets('$name sheet lays out at ${scale}x text', (tester) async {
            await pumpUi(
              tester,
              profileScreen(),
              device: device,
              textScale: scale,
            );
            unawaited(
              showMilaSheet<void>(
                tester.element(find.byType(ProfileView)),
                closeLabel: 'Close',
                builder: (_) => sheet(),
              ),
            );
            await settle(tester);
            expect(tester.takeException(), isNull);
            if (_hinge(device) case final hinge?) {
              // Only the sheet: the page behind it is dimmed.
              final inSheet = crossing(
                tester,
                hinge,
              ).where((entry) => !entry.startsWith('IconButton'));
              expect(inSheet, isEmpty);
            }
          });
        }
      }
    });
  }

  testWidgets('a flat book fold still splits the photo screens', (
    tester,
  ) async {
    for (final screen in [welcomeScreen, introsScreen, profileScreen]) {
      await pumpUi(tester, screen(), device: bookFlat);
      expect(crossing(tester, bookFlat.features.single.bounds), isEmpty);
    }
  });
}
