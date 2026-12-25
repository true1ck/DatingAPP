import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/app.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../../support/surfaces.dart';
import '../dates/cards.dart';

Future<void> _open(
  WidgetTester tester,
  TestApp app, {
  ContextType type = ContextType.intro,
  String? name = 'Ravi',
  Device? on,
}) async {
  await app.pump(tester, on: on);
  app.router
      .push<void>(
        Paths.report(context: type, contextId: introId, userId: otherId),
        extra: name,
      )
      .ignore();
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

bool _enabled(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    )
    .enabled;

void main() {
  testWidgets('112 comes first and needs no network', (tester) async {
    final app = TestApp.member();
    await _open(tester, app);
    app.safety.failWith = const NetworkError();
    app.network.add(false);
    await tester.pumpAndSettle();

    expect(find.text('In danger now? Call 112.'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('In danger now? Call 112.')).dy,
      lessThan(tester.getTopLeft(find.text('Made me feel unsafe')).dy),
    );
    await tester.tap(find.text('Call'));
    expect(app.dialler.called, ['112']);
  });

  testWidgets('a reason is needed, and the person is not told', (tester) async {
    final app = TestApp.member();
    await _open(tester, app);

    expect(find.text('Report Ravi'), findsOneWidget);
    expect(find.text("They won't be told who reported them."), findsOneWidget);
    expect(_enabled(tester, 'Send report'), isFalse);
    // Only a date can be a no-show.
    expect(find.text("Didn't come to the date"), findsNothing);
    // No time to reply and no team is promised.
    expect(find.textContaining('hours'), findsNothing);
    expect(find.textContaining('team'), findsNothing);
  });

  testWidgets('sends the report, blocks, and shows the reference', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app);

    await _tap(tester, find.text('Asked for money or codes'));
    int weeks() => app.intros.calls.where((c) => c.startsWith('week')).length;
    final read = weeks();
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(MilaApp)),
    );
    final dates = scope.read(datesRevisionProvider);
    await _tap(tester, find.text('Send report'));
    // Dates and chats are told too.
    expect(scope.read(datesRevisionProvider), greaterThan(dates));

    expect(app.safety.calls, contains('report $otherId scam true'));
    expect(find.text('We have your report.'), findsOneWidget);
    expect(find.text('Your reference is R-0001.'), findsOneWidget);
    expect(find.text('Your contact with Ravi has ended.'), findsOneWidget);

    // The week is read again.
    expect(weeks(), greaterThan(read));
    await _tap(tester, find.text('Done'));
    expect(app.location, Paths.intros);
    expect(find.text('We have your report.'), findsNothing);
  });

  testWidgets('a lesser report without a block changes nothing else', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app);

    await _tap(tester, find.text('Something else'));
    await _tap(tester, find.text('Also block Ravi'));
    expect(find.text('Your chat and plans stay as they are.'), findsOneWidget);
    await _tap(tester, find.text('Send report'));

    expect(app.safety.calls, contains('report $otherId other false'));
    expect(find.text('Your chat and plans stay as they are.'), findsOneWidget);
    expect(find.text('Your contact with Ravi has ended.'), findsNothing);
  });

  testWidgets('a serious reason ends contact even without a block', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app);

    await _tap(tester, find.text('Made me feel unsafe'));
    // Nothing to tick: it would change nothing.
    expect(find.text('Also block Ravi'), findsNothing);
    expect(
      find.text('A report like this ends your chat and any plans with Ravi.'),
      findsOneWidget,
    );
  });

  testWidgets('the sheet can be closed, and shows there is more below', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app, type: ContextType.date, on: Devices.small);
    // Cut off at the foot: the fade says so.
    final fade = find.descendant(
      of: find.byType(MilaSheet),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            (w.decoration as BoxDecoration?)?.gradient != null,
      ),
    );
    expect(fade, findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(MilaSheet), findsNothing);
    expect(app.safety.calls, isEmpty);
  });

  testWidgets('a report that did not go says so and can be sent again', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app);
    await _tap(tester, find.text('Something else'));
    app.safety.failWith = const RuleError(
      'rate_limited',
      message: "You've reached today's limit. If you're in danger, call 112.",
    );
    await _tap(tester, find.text('Send report'));

    expect(
      find.text("You've reached today's limit. If you're in danger, call 112."),
      findsOneWidget,
    );
    expect(find.text('We have your report.'), findsNothing);

    app.safety.failWith = null;
    await _tap(tester, find.text('Send report'));
    expect(find.text('We have your report.'), findsOneWidget);
  });

  for (final device in [Devices.small, Devices.phone]) {
    testWidgets('the block and a refusal stay in view at $device', (
      tester,
    ) async {
      final app = TestApp.member();
      await _open(tester, app, type: ContextType.date, on: device);
      await _tap(tester, find.text('Something else'));
      // In view beside the button: nobody blocks without seeing it.
      expect(find.text('Also block Ravi').hitTestable(), findsOneWidget);

      app.safety.failWith = const NetworkError();
      await _tap(tester, find.text('Send report'));

      expect(
        find.textContaining('No connection').hitTestable(),
        findsOneWidget,
      );
    });
  }

  testWidgets('blocking without a report asks first', (tester) async {
    final app = TestApp.member();
    await _open(tester, app);

    await _tap(tester, find.text('Block without reporting'));
    expect(find.text('Block Ravi?'), findsOneWidget);
    expect(app.safety.calls, isEmpty);
    await _tap(tester, find.text('Block'));

    expect(app.safety.calls, ['block $otherId']);
    expect(find.text("You've blocked Ravi."), findsOneWidget);
    await _tap(tester, find.text('Done'));
    expect(app.location, Paths.intros);
  });

  testWidgets('a date report can say they did not come', (tester) async {
    final app = TestApp.member()..now = DateTime.utc(2026, 12, 27, 14);
    await _open(tester, app, type: ContextType.date, name: null);

    expect(find.text('Report this person'), findsOneWidget);
    expect(find.text("Didn't come to the date"), findsOneWidget);
  });

  testWidgets('not while the date is still to come', (tester) async {
    final app = TestApp.member();
    await _open(tester, app, type: ContextType.date);

    expect(find.text('Something else'), findsOneWidget);
    expect(find.text("Didn't come to the date"), findsNothing);
  });

  testWidgets('a broken address still shows 112', (tester) async {
    final app = TestApp.member();
    await app.pump(tester);
    app.router.push<void>('/report?type=nonsense').ignore();
    await tester.pumpAndSettle();

    expect(find.text('In danger now? Call 112.'), findsOneWidget);
    expect(find.text('Send report'), findsNothing);
  });

  testWidgets('the intro story opens it', (tester) async {
    final app = TestApp.member()..now = DateTime.utc(2026, 12, 25, 9);
    app.intros.weekIntros = WeekIntros.fromJson(weekJson());
    await app.pump(tester);
    await _tap(tester, find.text('Meet Ravi'));

    await tester.tap(find.byTooltip('Report or block'));
    await tester.pumpAndSettle();

    expect(find.text('Report Ravi'), findsOneWidget);
  });

  testWidgets('picking a reason keeps the box for what happened in view', (
    tester,
  ) async {
    final app = TestApp.member();
    await _open(tester, app, type: ContextType.date, on: Devices.phone);
    final field = find.byType(MilaField);

    await _tap(tester, find.text('Made me feel unsafe'));

    expect(field.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(field).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('Send report')).top),
    );
  });

  group('a paid date with them', () {
    TestApp paid({required String refund}) {
      final app = TestApp.member();
      app.config.config = PublicConfig.fromJson(configJson(datePass: true));
      final date = bookedJson(paid: true);
      app.dates.list = dateList(
        upcoming: [
          {
            ...date,
            'other': {...personJson(), 'id': otherId},
            'cancel_policy': {
              'can_cancel': true,
              'refund_if_i_cancel_now': refund,
              'free_until': null,
            },
          },
        ],
      );
      return app;
    }

    testWidgets('a block too close to it says the money stays', (tester) async {
      final app = paid(refund: 'none');
      await _open(tester, app, type: ContextType.date);

      await _tap(tester, find.text('Block without reporting'));

      expect(
        find.text(
          "Your date starts within 6 hours, so your ₹399 date pass isn't "
          'refunded.',
        ),
        findsOneWidget,
      );
      expect(app.safety.calls, isEmpty);
    });

    testWidgets('a block in time says it comes back', (tester) async {
      final app = paid(refund: 'full');
      await _open(tester, app, type: ContextType.date);

      await _tap(tester, find.text('Block without reporting'));

      expect(find.text('Your ₹399 date pass is refunded.'), findsOneWidget);
    });

    for (final device in [Devices.small, Devices.landscape]) {
      testWidgets('the money line fits $device at twice the text', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final app = paid(refund: 'none');
        await _open(tester, app, type: ContextType.date, on: device);
        await _tap(tester, find.text('Something else'));
        expect(find.textContaining("isn't refunded."), findsOneWidget);
        await _tap(tester, find.text('Block without reporting'));
        expect(find.textContaining("isn't refunded."), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a serious report returns it, a lesser one does not', (
      tester,
    ) async {
      final app = paid(refund: 'none');
      await _open(tester, app, type: ContextType.date);

      await _tap(tester, find.text('Made me feel unsafe'));
      expect(
        find.textContaining('Your ₹399 date pass is refunded.'),
        findsOneWidget,
      );

      await _tap(tester, find.text('Something else'));
      expect(find.textContaining("isn't refunded."), findsOneWidget);
    });
  });

  testWidgets('the reason just ticked stays in sight at large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final app = TestApp.member();
    await _open(tester, app, on: Devices.compact);
    final reason = find.widgetWithText(RadioRow, 'Rude or harassing messages');
    await _tap(tester, reason);

    final list = find.ancestor(of: reason, matching: find.byType(Scrollable));
    final seen = tester.getRect(list.first);
    expect(tester.getRect(reason).top, greaterThanOrEqualTo(seen.top));
    expect(tester.getRect(reason).bottom, lessThanOrEqualTo(seen.bottom));
  });

  group('fits every window', () {
    for (final device in [
      Devices.small,
      Devices.phone,
      Devices.foldFlat,
      Devices.landscape,
    ]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('$device at $scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final semantics = tester.ensureSemantics();
          final app = TestApp.member();
          await _open(tester, app, type: ContextType.date, on: device);
          expectNoBareText(tester);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await _tap(tester, find.text('Made me feel unsafe'));
          await _tap(tester, find.text('Send report'));
          expect(find.text('Your reference is R-0001.'), findsOneWidget);
          expectNoBareText(tester);
          expect(tester.takeException(), isNull);
          semantics.dispose();
        });
      }
    }
  });
}
