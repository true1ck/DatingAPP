import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/devices.dart';
import 'support/harness.dart';
import 'support/screens.dart';

/// Black in both themes, so one golden is enough.
final Map<String, Widget Function()> _photoScreens = {
  'welcome': welcomeScreen,
  'reveal': revealScreen,
  'intros': introsScreen,
  'today': todayScreen,
};

Widget _signIn() => signInScreen(
  phone: TextEditingController(text: '98450 12345'),
  code: TextEditingController(text: '482'),
);

final Map<String, Widget Function()> _contentScreens = {
  'profile': profileScreen,
  'dates': datesScreen,
  'events': eventsScreen,
  'waitlist': waitlistScreen,
  'verify': verifyScreen,
  'preferences': preferencesScreen,
  'interview': interviewScreen,
  'sign_in': _signIn,
  'you': youScreen,
};

final Map<String, Widget Function()> _sheets = {
  'yes_sheet': yesSheet,
  'pass_sheet': passSheet,
  'report_sheet': reportSheet,
};

/// Sizes beyond the usual phone, for the screens whose layout changes most.
final Map<String, List<Device>> _elsewhere = {
  'welcome': [smallPhone, bookFlat, landscape, tableTop, tablet],
  'intros': [smallPhone, bookFlat, landscape, tableTop, tablet],
  'profile': [smallPhone, bookHalf, landscape, tableTop, tablet],
  'reveal': [smallPhone, landscape],
  'preferences': [smallPhone, landscape],
  'events': [dualScreen, tabletPortrait],
  'dates': [flipCover],
};

Future<void> _openSheet(WidgetTester tester, Widget Function() sheet) async {
  unawaited(
    showMilaSheet<void>(
      tester.element(find.byType(ProfileView)),
      closeLabel: 'Close',
      builder: (_) => sheet(),
    ),
  );
  await settle(tester);
}

Future<void> _golden(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/screens/$name.png'),
  );
}

void main() {
  for (final MapEntry(key: name, value: screen) in {
    ..._photoScreens,
    ..._contentScreens,
  }.entries) {
    testWidgets('golden: $name on a phone', (tester) async {
      await pumpUi(tester, screen());
      await _golden(tester, '${name}_${phone.name}');
    });
  }

  for (final MapEntry(key: name, value: screen) in _contentScreens.entries) {
    testWidgets('golden: $name on a phone, dark', (tester) async {
      await pumpUi(tester, screen(), brightness: Brightness.dark);
      await _golden(tester, '${name}_${phone.name}_dark');
    });
  }

  for (final MapEntry(key: name, value: devices) in _elsewhere.entries) {
    final screen = _photoScreens[name] ?? _contentScreens[name]!;
    for (final device in devices) {
      testWidgets('golden: $name on $device', (tester) async {
        await pumpUi(tester, screen(), device: device);
        await _golden(tester, '${name}_${device.name}');
      });
    }
  }

  for (final name in ['intros', 'profile', 'events', 'preferences']) {
    testWidgets('golden: $name at 2.0 text', (tester) async {
      final screen = _photoScreens[name] ?? _contentScreens[name]!;
      await pumpUi(tester, screen(), textScale: 2);
      await _golden(tester, '${name}_${phone.name}_text2');
    });
  }

  for (final MapEntry(key: name, value: sheet) in _sheets.entries) {
    for (final brightness in Brightness.values) {
      final suffix = brightness == Brightness.dark ? '_dark' : '';
      testWidgets('golden: $name$suffix', (tester) async {
        await pumpUi(tester, profileScreen(), brightness: brightness);
        await _openSheet(tester, sheet);
        await _golden(tester, '${name}_${phone.name}$suffix');
      });
    }
  }

  for (final device in [bookHalf, landscape, tablet, smallPhone]) {
    testWidgets('golden: yes sheet on $device', (tester) async {
      await pumpUi(tester, profileScreen(), device: device);
      await _openSheet(tester, yesSheet);
      await _golden(tester, 'yes_sheet_${device.name}');
    });
  }
}
