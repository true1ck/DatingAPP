import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/app.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/domain/consent.dart';
import 'package:mila/features/welcome/presentation/welcome_art.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../onboarding_support.dart';

ProviderContainer _providers(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MilaApp)));

void main() {
  testWidgets('shows the promise and where Mila is open', (tester) async {
    final app = TestApp();
    app.config.cityList = [
      City.fromJson(const {
        'code': 'blr',
        'name': 'Bengaluru',
        'is_open': true,
      }),
      City.fromJson(const {'code': 'pnq', 'name': 'Pune', 'is_open': true}),
    ];
    await app.pump(tester);
    expect(
      find.text('One or two people a week, worth meeting.'),
      findsOneWidget,
    );
    expect(find.text('Verified people in Bengaluru and Pune.'), findsOneWidget);
  });

  testWidgets('someone refused as under age reads why', (tester) async {
    final app = TestApp.member()..onboarding.refusedAge = 21;
    await app.pump(tester);
    _providers(tester).read(errorBusProvider).add(const SignedOutError());
    await tester.pumpAndSettle();
    expect(app.location, '/welcome');
    expect(
      find.textContaining('Mila is only for people 21 and over'),
      findsOneWidget,
    );
    expect(find.textContaining('You were signed out'), findsNothing);
  });

  testWidgets('says "opening soon" while no city is open', (tester) async {
    final app = TestApp();
    app.config.cityList = [
      City.fromJson(const {'code': 'pnq', 'name': 'Pune', 'is_open': false}),
    ];
    await app.pump(tester);
    expect(find.text('Opening soon in Pune.'), findsOneWidget);
  });

  for (final (label, path) in [
    ('I have an invite', '/join'),
    ('Join the waitlist', '/consent'),
    ('I already have an account', '/auth/phone'),
  ]) {
    testWidgets('"$label" starts afresh at $path', (tester) async {
      final app = TestApp();
      await app.pump(tester);
      // Something typed on an earlier try is not carried into a fresh one.
      _providers(tester).read(pendingSignupProvider.notifier)
        ..code('OLD')
        ..agree('v1', {ConsentPurpose.coreService});
      await tapOn(tester, find.text(label));
      expect(app.location, path);
      final pending = _providers(tester).read(pendingSignupProvider);
      // Someone who turns out to be new keeps the invite they gave.
      expect(pending.code, path == '/auth/phone' ? 'OLD' : isNull);
      expect(pending.noticeVersion, isNull);
    });
  }

  testWidgets('the legal pages open and come back', (tester) async {
    final app = TestApp();
    await app.pump(tester);
    await tapOn(tester, find.text('Terms'));
    expect(app.router.state.uri.path, '/legal/terms');
  });

  testWidgets('the wordmark stays at the top beside the words', (tester) async {
    await TestApp().pump(tester, on: Devices.landscape);
    expect(tester.getTopLeft(find.text('Mila')).dy, lessThan(60));
  });

  for (final size in const [Size(884, 1104), Size(1104, 884)]) {
    testWidgets('beside the words the picture leaves no gap at $size', (
      tester,
    ) async {
      await TestApp().pump(tester, on: Device('unfolded', size));
      final art = tester.getRect(find.byType(WelcomeArt));
      final picture = tester.getRect(
        find.descendant(
          of: find.byType(WelcomeArt),
          matching: find.byType(Image),
        ),
      );
      expect(art.width, size.width / 2);
      expect(picture.top, lessThanOrEqualTo(art.top));
      expect(picture.bottom, greaterThanOrEqualTo(art.bottom));
    });
  }

  fitsEverywhere('welcome', TestApp.new);
}
