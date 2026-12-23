import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import '../support/devices.dart';
import '../support/harness.dart';
import '../support/screens.dart';

MilaWindow _window(Device device) => MilaWindow.fromData(
  MediaQueryData(size: device.size, displayFeatures: device.features),
);

/// Folds, unfolds or rotates the open app.
Future<void> _become(WidgetTester tester, Device device) async {
  useDevice(tester, device);
  await settle(tester);
}

void main() {
  group('window rules', () {
    test('width classes', () {
      expect(_window(smallPhone).width, WidthClass.small);
      expect(_window(phone).width, WidthClass.compact);
      expect(_window(bookFlat).width, WidthClass.medium);
      expect(_window(tablet).width, WidthClass.expanded);
    });

    test('rail, two panes, table-top and short', () {
      expect(_window(phone).rail, isFalse);
      expect(_window(landscape).rail, isTrue);
      expect(_window(bookFlat).rail, isTrue);
      expect(_window(bookFlat).twoPane, isTrue);
      expect(_window(dualScreen).twoPane, isTrue);
      expect(_window(tablet).twoPane, isTrue);
      expect(_window(tabletPortrait).twoPane, isFalse);
      expect(_window(tableTop).tabletop, isTrue);
      expect(_window(bookHalf).tabletop, isFalse);
      expect(_window(landscape).short, isTrue);
      expect(_window(flipCover).sideBySide, isFalse);
      expect(_window(landscape).sideBySide, isTrue);
      expect(_window(smallPhone).small, isTrue);
    });

    test('panes split at the fold, leaving the hinge empty', () {
      expect(_window(bookFlat).leftExtent, 336.5);
      expect(_window(bookFlat).gapExtent, 0);
      expect(_window(dualScreen).leftExtent, 416.5);
      expect(_window(dualScreen).gapExtent, 8);
      expect(_window(bookFlat).hinge!.separating, isFalse);
      expect(_window(bookHalf).hinge!.separating, isTrue);
      expect(_window(dualScreen).hinge!.separating, isTrue);
    });
  });

  group('list and detail', () {
    Widget frame() => _Tabs();

    testWidgets('one at a time on a phone, side by side unfolded', (
      tester,
    ) async {
      await pumpUi(tester, frame());
      expect(find.text('Row 0'), findsOneWidget);
      expect(find.text('Choose one'), findsNothing);
      await _become(tester, tablet);
      expect(find.text('Choose one'), findsOneWidget);
      await tester.tap(find.text('Row 2'));
      await settle(tester);
      expect(find.text('Detail 2'), findsOneWidget);
      expect(find.text('Row 2'), findsOneWidget);
      final list = tester.getRect(find.text('Row 2'));
      final detail = tester.getRect(find.text('Detail 2'));
      expect(list.right, lessThan(detail.left));
      await _become(tester, phone);
      expect(find.text('Detail 2'), findsOneWidget);
      expect(find.text('Row 2'), findsNothing);
    });

    testWidgets('folding keeps scroll position, typed text and the tab', (
      tester,
    ) async {
      await pumpUi(tester, frame());
      await tester.drag(find.text('Row 4'), const Offset(0, -400));
      await settle(tester);
      final before = tester.getTopLeft(find.text('Row 10')).dy;
      await tester.tap(find.text('Row 10'));
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'half written');
      for (final device in [bookFlat, tablet, landscape, phone]) {
        await _become(tester, device);
        expect(tester.takeException(), isNull);
        expect(find.text('half written'), findsOneWidget, reason: '$device');
      }
      await tester.tap(find.byTooltip('Back'));
      await settle(tester);
      expect(tester.getTopLeft(find.text('Row 10')).dy, closeTo(before, 1));
    });
  });

  group('pages keep their place', () {
    testWidgets('a form keeps its text and offset through every posture', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpUi(
        tester,
        MilaScaffold(
          controller: controller,
          footer: MilaButton(label: 'Save', onPressed: () {}),
          body: Column(
            children: [
              const MilaField(hintText: 'Answer'),
              for (var i = 0; i < 30; i++) MilaRow(title: 'Line $i'),
            ],
          ),
        ),
      );
      await tester.enterText(find.byType(EditableText), 'still here');
      // Let the field bring its caret into view first.
      await settle(tester);
      controller.jumpTo(300);
      await settle(tester);
      for (final device in [bookHalf, tableTop, dualScreen, tablet, phone]) {
        await _become(tester, device);
        expect(tester.takeException(), isNull);
        expect(controller.offset, closeTo(300, 1), reason: '$device');
        expect(
          find.text('still here', skipOffstage: false),
          findsOneWidget,
          reason: '$device',
        );
      }
    });

    testWidgets('on a table the actions move below the fold', (tester) async {
      await pumpUi(
        tester,
        MilaScaffold(
          footer: MilaButton(label: 'Save', onPressed: () {}),
          body: const MilaHeading(title: 'Above'),
        ),
        device: tableTop,
      );
      expect(tester.getRect(find.text('Above')).bottom, lessThan(440));
      expect(tester.getRect(find.byType(MilaButton)).top, greaterThan(440));
    });

    testWidgets('beside a hinge a page keeps to the leading side', (
      tester,
    ) async {
      for (final direction in TextDirection.values) {
        await pumpUi(
          tester,
          Directionality(
            textDirection: direction,
            child: const MilaScaffold(body: MilaHeading(title: 'Title')),
          ),
          device: dualScreen,
        );
        final rect = tester.getRect(find.text('Title'));
        if (direction == TextDirection.ltr) {
          expect(rect.right, lessThanOrEqualTo(416.5));
        } else {
          expect(rect.left, greaterThanOrEqualTo(424.5));
        }
      }
    });

    testWidgets('a profile stays where it was read when turned', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpUi(tester, profileScreen(controller: controller));
      await tester.scrollUntilVisible(
        find.text('I am learning'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      // Mid-screen, clear of the bars above and below.
      await Scrollable.ensureVisible(
        tester.element(find.text('I am learning')),
        alignment: 0.3,
      );
      await settle(tester);
      final read = controller.offset;
      for (final device in [landscape, phone]) {
        await _become(tester, device);
        expect(tester.takeException(), isNull);
        expect(
          find.text('I am learning').hitTestable(),
          findsWidgets,
          reason: '$device',
        );
      }
      expect(controller.offset, closeTo(read, 1));
    });

    testWidgets('the story stays on the same introduction', (tester) async {
      await pumpUi(tester, introsScreen());
      await tester.drag(find.byType(PageView), const Offset(-300, 0));
      await settle(tester);
      for (final device in [bookFlat, landscape, tableTop, phone]) {
        await _become(tester, device);
        expect(tester.takeException(), isNull);
        expect(
          find.text("See Kabir's profile"),
          findsOneWidget,
          reason: '$device',
        );
      }
    });
  });

  group('sheets', () {
    Future<void> open(WidgetTester tester) async {
      await pumpUi(tester, profileScreen());
      unawaited(
        showMilaSheet<void>(
          tester.element(find.byType(ProfileView)),
          closeLabel: 'Close',
          builder: (_) => yesSheet(),
        ),
      );
      await settle(tester);
    }

    testWidgets('stays open, with its note, while the window changes', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(find.byType(EditableText), 'see you there');
      for (final device in [landscape, tablet, bookHalf, phone]) {
        await _become(tester, device);
        expect(tester.takeException(), isNull);
        expect(find.text('see you there'), findsOneWidget, reason: '$device');
      }
    });

    testWidgets('is a bottom sheet, a panel or a page', (tester) async {
      await open(tester);
      // Narrow: against the bottom edge, full width.
      var title = tester.getRect(find.text('Say yes to Aarav'));
      expect(title.left, 24);
      expect(find.byTooltip('Close'), findsNothing);

      await _become(tester, tablet);
      title = tester.getRect(find.text('Say yes to Aarav'));
      expect(title.left, greaterThan((1366 - MilaSizes.sheetPanel) / 2));
      expect(title.left, lessThan(683));

      await _become(tester, landscape);
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(find.text('Say yes to Aarav'), findsNothing);
    });

    testWidgets('keeps its actions above the keyboard', (tester) async {
      await open(tester);
      useDevice(tester, phone, keyboard: 320);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.text('Send yes')).bottom,
        lessThanOrEqualTo(844 - 320),
      );
    });
  });

  testWidgets('the tab bar becomes a rail without losing the page', (
    tester,
  ) async {
    await pumpUi(tester, _Tabs());
    expect(find.byType(MilaTabBar), findsOneWidget);
    expect(find.byType(MilaRail), findsNothing);
    final state = tester.state(find.byType(ListDetail));
    await _become(tester, landscape);
    expect(find.byType(MilaRail), findsOneWidget);
    expect(find.byType(MilaTabBar), findsNothing);
    expect(tester.state(find.byType(ListDetail)), same(state));
  });
}

/// The tab frame around a list whose rows open a form.
class _Tabs extends StatefulWidget {
  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  final _text = TextEditingController();
  int? _open;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MilaNavScaffold(
    tabs: tabs,
    currentIndex: 1,
    onTap: (_) {},
    child: ListDetail(
      list: MilaScaffold(
        body: Column(
          children: [
            for (var i = 0; i < 30; i++)
              MilaRow(title: 'Row $i', onTap: () => setState(() => _open = i)),
          ],
        ),
      ),
      placeholder: const Center(child: EmptyBlock(title: 'Choose one')),
      detail: _open == null
          ? null
          : MilaScaffold(
              onBack: () => setState(() => _open = null),
              backLabel: 'Back',
              body: Column(
                children: [
                  MilaHeading(title: 'Detail $_open'),
                  MilaField(controller: _text),
                ],
              ),
            ),
    ),
  );
}
