import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/harness.dart';

final Finder _ring = find.byKey(const ValueKey('focus-ring'));

Rect _around(WidgetTester tester) =>
    (tester.widget<CustomPaint>(_ring).painter! as FocusRingPainter).around;

Future<void> _tab(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await settle(tester);
}

void main() {
  testWidgets('the keyboard shows where it is, a touch takes that away', (
    tester,
  ) async {
    var pressed = 0;
    await pumpUi(
      tester,
      FocusRing(
        child: MilaScaffold(
          body: Column(
            children: [
              MilaButton(label: 'First', onPressed: () {}),
              const SizedBox(height: 40),
              Pressable(
                onTap: () => pressed++,
                child: const SizedBox(
                  width: 120,
                  height: 80,
                  child: Text('A picture'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(_ring, findsNothing);

    await _tab(tester);
    expect(_around(tester), tester.getRect(find.byType(FilledButton)));

    await _tab(tester);
    expect(
      _around(tester),
      tester.getRect(find.byType(FocusableActionDetector).last),
    );
    // What a tap does, a key does.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(pressed, 1);

    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(_ring, findsNothing);
  });

  testWidgets('focus that a touch left behind draws no outline', (
    tester,
  ) async {
    await pumpUi(
      tester,
      MilaScaffold(
        body: Column(
          children: [
            MilaButton(label: 'Back', onPressed: () {}),
            MilaButton(
              label: 'Check again',
              variant: MilaButtonVariant.text,
              onPressed: () {},
            ),
            YesButton(label: 'Send yes', onPressed: () {}),
          ],
        ),
      ),
    );
    final buttons = tester.widgetList<ButtonStyleButton>(
      find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    expect(buttons, hasLength(3));
    for (final button in buttons) {
      final side = button.style!.side!;
      expect(side.resolve({WidgetState.focused}), side.resolve({}));
    }
  });

  testWidgets('a screen reader is told which tab the keyboard is on', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpUi(
      tester,
      Scaffold(
        bottomNavigationBar: MilaTabBar(
          tabs: const [
            MilaTab(icon: MilaIcons.intros, label: 'Intros'),
            MilaTab(icon: MilaIcons.dates, label: 'Dates'),
          ],
          currentIndex: 0,
          onTap: (_) {},
        ),
      ),
    );
    await _tab(tester);
    await _tab(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Dates')),
      isSemantics(label: 'Dates', isFocused: true),
    );
    semantics.dispose();
  });
}
