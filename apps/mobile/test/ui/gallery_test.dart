import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/gallery/gallery.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/devices.dart';
import 'support/harness.dart';

final List<Device> _devices = [
  smallPhone,
  phone,
  landscape,
  tableTop,
  bookHalf,
  tablet,
];

/// The gallery's own scrolling page.
ScrollableState _page(WidgetTester tester) => tester.state<ScrollableState>(
  find
      .descendant(
        of: find.byKey(const PageStorageKey<String>('page body')),
        matching: find.byType(Scrollable),
      )
      .first,
);

/// Scrolls from top to bottom, building everything on the way.
Future<void> _readThrough(WidgetTester tester) async {
  final position = _page(tester).position..jumpTo(0);
  await settle(tester);
  while (position.pixels < position.maxScrollExtent) {
    position.jumpTo((position.pixels + 300).clamp(0, position.maxScrollExtent));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull, reason: 'at ${position.pixels}');
  }
}

Future<void> _choose(WidgetTester tester, String option) async {
  _page(tester).position.jumpTo(0);
  await settle(tester);
  await Scrollable.ensureVisible(
    tester.element(find.text(option)),
    alignment: 0.5,
  );
  await settle(tester);
  await tester.tap(find.text(option));
  await settle(tester);
}

void main() {
  for (final device in _devices) {
    testWidgets('gallery reads through on $device', (tester) async {
      await pumpUi(tester, const MilaGallery(), device: device);
      await _readThrough(tester);
      for (final option in ['Dark', 'Photo', 'Text 2.0']) {
        await _choose(tester, option);
        await _readThrough(tester);
      }
    });

    testWidgets('gallery full screens open and close on $device', (
      tester,
    ) async {
      await pumpUi(tester, const MilaGallery(), device: device);

      Future<void> open(String row) async {
        final finder = find.widgetWithText(MilaRow, row);
        await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
        await settle(tester);
        await tester.tap(finder);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: row);
      }

      Future<void> close() async {
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await settle(tester);
        expect(tester.takeException(), isNull);
      }

      await open('Introduction story');
      expect(find.byType(IntroStory), findsOneWidget);
      await close();
      await open('Profile');
      expect(find.byType(ProfileView), findsOneWidget);
      await close();
      await open('Tabs and list-detail');
      await tester.tap(find.text('Item 2'));
      await settle(tester);
      expect(find.byType(ListDetail), findsOneWidget);
      await close();
      await open('Sheet');
      expect(find.byType(MilaSheet), findsOneWidget);
      await close();
      expect(find.byType(MilaSheet), findsNothing);
    });
  }
}
