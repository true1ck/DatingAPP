import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/features/auth/application/sent_code.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../onboarding_support.dart';

const _number = '9876543210';

Future<TestApp> _atPhone(WidgetTester tester) async {
  final app = TestApp()..config.config = configWith();
  await app.pump(tester);
  await goTo(tester, app, '/auth/phone');
  return app;
}

Future<TestApp> _atCode(WidgetTester tester) async {
  final app = await _atPhone(tester);
  await tester.enterText(find.byType(TextField), _number);
  await tester.pumpAndSettle();
  await tapOn(tester, find.text('Send code'));
  return app;
}

bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<MilaButton>(find.widgetWithText(MilaButton, label))
        .onPressed !=
    null;

void main() {
  test('takes real numbers and reviewers numbers, nothing else', () {
    expect(isMobileNumber('9876543210'), isTrue);
    expect(isMobileNumber('6000000000'), isTrue);
    expect(isMobileNumber('0012345678'), isTrue);
    expect(isMobileNumber('5876543210'), isFalse);
    expect(isMobileNumber('0123456789'), isFalse);
    expect(isMobileNumber('987654321'), isFalse);
  });

  group('the number', () {
    testWidgets('needs ten digits before a code can be asked for', (
      tester,
    ) async {
      final app = await _atPhone(tester);
      expect(_enabled(tester, 'Send code'), isFalse);
      await tester.enterText(find.byType(TextField), '12345 67890');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      // Ten digits were typed: say what is wrong with them.
      expect(
        find.text('A mobile number starts with 6, 7, 8 or 9.'),
        findsOneWidget,
      );
      expect(app.auth.calls, isEmpty);
    });

    testWidgets('a reviewer number starting 00 is accepted', (tester) async {
      final app = await _atPhone(tester);
      await tester.enterText(find.byType(TextField), '0012345678');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      expect(app.auth.calls, ['requestCode +910012345678']);
      expect(app.location, '/auth/otp');
    });

    testWidgets('a code that could not be sent says why', (tester) async {
      final app = await _atPhone(tester);
      app.auth.failWith = const NetworkError();
      await tester.enterText(find.byType(TextField), _number);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      expect(app.location, '/auth/phone');
      expect(find.textContaining('connection'), findsOneWidget);
    });
  });

  group('after a reload', () {
    /// Starts again with what the device kept, at the address it was on.
    Future<void> reload(WidgetTester tester, TestApp app, String path) async {
      await tester.pumpWidget(const SizedBox());
      tester.platformDispatcher.defaultRouteNameTestValue = path;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      await app.pump(tester);
    }

    testWidgets('the code screen still knows the number', (tester) async {
      final app = await _atCode(tester);
      await reload(tester, app, '/auth/otp');
      expect(app.location, '/auth/otp');
      expect(find.text('We sent it to +91 98765 43210.'), findsOneWidget);
    });

    testWidgets('an old code is not asked for again', (tester) async {
      final app = await _atCode(tester);
      app.now = app.now.add(const Duration(minutes: 16));
      await reload(tester, app, '/auth/otp');
      expect(app.location, '/auth/phone');
    });

    testWidgets('what was agreed and typed is still there', (tester) async {
      final app = await _atPhone(tester);
      app.secure.values[pendingSignupKey] = jsonEncode({
        'notice': 'v1',
        'purposes': ['core_service'],
        'code': 'QAMA2345',
        'at': app.now.toIso8601String(),
      });
      await reload(tester, app, '/auth/phone');
      await tester.enterText(find.byType(TextField), _number);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      app.onboarding.current = onboardingAt('phone_verified', '/join');
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pumpAndSettle();
      expect(app.consent.calls, contains('accept v1 core_service'));
      expect(app.join.calls, contains('redeemCode QAMA2345'));
      // Used, so nothing of it stays on the device.
      expect(app.secure.values, isNot(contains(pendingSignupKey)));
      expect(app.secure.values, isNot(contains(sentCodeKey)));
    });
  });

  group('the code', () {
    testWidgets('six digits sign in', (tester) async {
      final app = await _atCode(tester);
      expect(find.text('We sent it to +91 98765 43210.'), findsOneWidget);
      app.onboarding.current = onboardingAt('phone_verified', '/consent');
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pumpAndSettle();
      expect(app.auth.calls, contains('verifyCode +91$_number 123456'));
      expect(app.location, '/consent');
    });

    testWidgets('an SMS the phone reads fills the code in', (tester) async {
      final app = TestApp()
        ..config.config = configWith()
        ..smsCode.code = '654321';
      app.onboarding.current = onboardingAt('phone_verified', '/consent');
      await app.pump(tester);
      await goTo(tester, app, '/auth/phone');
      await tester.enterText(find.byType(TextField), _number);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      expect(app.auth.calls, contains('verifyCode +91$_number 654321'));
    });

    testWidgets('a wrong code is cleared and explained', (tester) async {
      final app = await _atCode(tester);
      app.auth.failWith = const RuleError('otp_expired');
      await tester.enterText(find.byType(TextField), '000000');
      await tester.pumpAndSettle();
      expect(app.location, '/auth/otp');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(app.haptics.felt, contains('warning'));

      app.auth.failWith = const RuleError('rate_limited');
      await tester.enterText(find.byType(TextField), '000000');
      await tester.pumpAndSettle();
      expect(
        find.text('Too many wrong codes. Wait 15 minutes, then try again.'),
        findsOneWidget,
      );
    });

    testWidgets('after a while, everyone is told what to do if none came', (
      tester,
    ) async {
      final app = await _atCode(tester);
      expect(find.textContaining('No code yet?'), findsNothing);
      app.now = app.now.add(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final address = app.config.config.supportEmail;
      expect(address, isNotEmpty);
      expect(
        find.text('No code yet? Send a new one, or write to $address.'),
        findsOneWidget,
      );
      expect(find.text("We've asked for a new code."), findsNothing);
      // Asking again says so, and the advice stays.
      await tapOn(tester, find.text('Send a new code'));
      expect(find.text("We've asked for a new code."), findsOneWidget);
      expect(
        find.text('No code yet? Try again later, or write to $address.'),
        findsOneWidget,
      );
    });

    testWidgets('with no address to write to, it still says so', (
      tester,
    ) async {
      final app = TestApp()
        ..config.config = PublicConfig.fromJson({
          ...configJson(),
          'support_email': '',
        });
      await app.pump(tester);
      await goTo(tester, app, '/auth/phone');
      await tester.enterText(find.byType(TextField), _number);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      app.now = app.now.add(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.text('No code yet? Send a new one, or write to support.'),
        findsOneWidget,
      );
    });

    testWidgets('a new one can be asked for after half a minute', (
      tester,
    ) async {
      final app = await _atCode(tester);
      expect(find.text('You can ask for a new code in 30 s'), findsOneWidget);
      app.now = app.now.add(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send a new code'));
      expect(
        app.auth.calls.where((call) => call.startsWith('requestCode')),
        hasLength(2),
      );
      expect(find.textContaining('You can ask for a new code'), findsOneWidget);
    });

    testWidgets('back with the same number goes to the code, not the server', (
      tester,
    ) async {
      final app = await _atCode(tester);
      await tapOn(tester, find.text('Change number'));
      await tapOn(tester, find.text('Send code'));
      expect(app.location, '/auth/otp');
      expect(
        app.auth.calls.where((call) => call.startsWith('requestCode')),
        hasLength(1),
      );
    });

    testWidgets('a number sent a code moments ago is said in our words', (
      tester,
    ) async {
      final app = await _atPhone(tester);
      app.auth.failWith = const RuleError('code_cooldown', retryable: true);
      await tester.enterText(find.byType(TextField), _number);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Send code'));
      expect(
        find.text('A code was just sent. Wait half a minute, then ask again.'),
        findsOneWidget,
      );
    });

    testWidgets('the number can be changed', (tester) async {
      final app = await _atCode(tester);
      await tapOn(tester, find.text('Change number'));
      expect(app.location, '/auth/phone');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '98765 43210',
      );
    });

    testWidgets('opened without a number, asks for it', (tester) async {
      final app = TestApp();
      await app.pump(tester);
      await goTo(tester, app, '/auth/otp');
      expect(app.location, '/auth/phone');
    });
  });

  fitsEverywhere('the number', TestApp.new, path: '/auth/phone');

  group('the code fits', () {
    for (final device in [...layoutDevices, Devices.foldFlat]) {
      testWidgets('$device, at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = TestApp()..config.config = configWith();
        await app.pump(tester, on: device);
        await goTo(tester, app, '/auth/phone');
        await tester.enterText(find.byType(TextField), _number);
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('Send code'));
        expect(app.location, '/auth/otp');
        expect(tester.takeException(), isNull);
        // With the line about a code that never came.
        app.now = app.now.add(const Duration(seconds: 31));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No code yet?', skipOffstage: false),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
