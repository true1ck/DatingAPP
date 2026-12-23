import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/devices.dart';
import 'support/harness.dart';
import 'support/screens.dart';

/// Phones, a short window, and every fold posture, folded and unfolded.
final List<Device> _devices = [
  smallPhone,
  phone,
  flipCover,
  landscape,
  foldOuter,
  bookFlat,
  bookHalf,
  dualScreen,
  tableTop,
  tablet,
];

/// Scrolls the column that holds [inside] as far as it goes.
Future<void> _toTheEnd(WidgetTester tester, Finder inside) async {
  Scrollable.of(tester.element(inside)).position
      .jumpTo(Scrollable.of(tester.element(inside)).position.maxScrollExtent);
  await settle(tester);
}

void main() {
  for (final device in _devices) {
    for (final scale in [1.0, 2.0]) {
      for (final brightness in Brightness.values) {
        final at = '$device, ${scale}x text, ${brightness.name}';

        testWidgets('a profile ends above its actions on $at', (tester) async {
          await pumpUi(
            tester,
            profileScreen(),
            device: device,
            brightness: brightness,
            textScale: scale,
          );
          final last = find.widgetWithText(TextButton, 'Report or block Aarav');
          await _toTheEnd(tester, last);
          final bar = tester.getRect(find.byType(ProfileActionBar));
          expect(
            tester.getRect(last).bottom,
            lessThanOrEqualTo(bar.top + 0.01),
          );
          expect(last.hitTestable(), findsOneWidget);

          // Both buttons stand wholly on opaque paper.
          final buttons = tester
              .getRect(find.widgetWithText(OutlinedButton, 'Pass'))
              .expandToInclude(tester.getRect(find.byType(YesButton)));
          final grounds = find.descendant(
            of: find.byType(ProfileActionBar),
            matching: find.byWidgetPredicate(
              (w) => w is ColoredBox && w.color.a == 1,
            ),
          );
          final ground = tester.getRect(grounds.first);
          expect(ground.contains(buttons.topLeft), isTrue);
          expect(
            ground.contains(buttons.bottomRight - const Offset(0.1, 0.1)),
            isTrue,
          );
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('a form ends above its footer on $device, ${scale}x text', (
        tester,
      ) async {
        await pumpUi(
          tester,
          preferencesScreen(),
          device: device,
          textScale: scale,
        );
        // The last row of the form.
        final last = find.text('Diet');
        await _toTheEnd(tester, last);
        final footer = tester.getRect(find.byType(BigNumber));
        final row = tester.getRect(last);
        // Above the actions, unless a fold already separates the two.
        expect(row.bottom, lessThanOrEqualTo(footer.top + 0.01));
      });

      testWidgets('a tab page ends above the tab bar on $device, ${scale}x', (
        tester,
      ) async {
        await pumpUi(tester, youScreen(), device: device, textScale: scale);
        final last = find.text('Help and safety');
        await _toTheEnd(tester, last);
        expect(last.hitTestable(), findsOneWidget);
        final bar = find.byType(MilaTabBar);
        if (bar.evaluate().isNotEmpty) {
          expect(
            tester.getRect(last).bottom,
            lessThanOrEqualTo(tester.getRect(bar).top),
          );
        }
      });
    }
  }

  testWidgets('a count footer stays short with large text', (tester) async {
    await pumpUi(tester, preferencesScreen(), textScale: 2);
    final top = tester.getRect(find.byType(BigNumber)).top;
    final bottom = tester.getRect(find.byType(MilaButton)).bottom;
    expect(bottom - top, lessThan(phone.size.height * 0.28));
  });
}
