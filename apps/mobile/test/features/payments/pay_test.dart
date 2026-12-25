import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/config.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/domain/payment.dart';
import 'package:mila/ui/mila_ui.dart';

import '../../support/app.dart';
import '../../support/devices.dart';
import '../../support/json.dart';
import '../dates/cards.dart';

final Json owed = heldJson('pay', payer: 'me', status: 'pending_payment');

PaymentOrder order() => PaymentOrder.fromJson(const {
  'payment_id': 'payment-1',
  'order_id': 'order_1',
  'amount_paise': 39900,
  'currency': 'INR',
  'key_id': 'key',
  'name': 'Mila',
  'description': 'Date pass',
  'prefill': {'contact': '+910000000000'},
  'pay_by': '2026-12-23T14:30:00+00:00',
});

TestApp app({bool datePass = true, Json? date}) {
  final app = TestApp.member();
  app.config.config = PublicConfig.fromJson(configJson(datePass: datePass));
  app.dates.card = card(date ?? owed);
  app.payments.order = order();
  return app;
}

Future<void> open(WidgetTester tester, TestApp app, {Device? on}) async {
  await app.pump(tester, on: on);
  app.router.go('/dates/$dateId/pay');
  await tester.pumpAndSettle();
}

Future<void> tapPay(WidgetTester tester) async {
  await tester.tap(find.text('Pay ₹399').last);
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('the date screen leads to the sheet', (tester) async {
    final t = app();
    await t.pump(tester);
    t.router.go('/dates/$dateId');
    await tester.pumpAndSettle();
    expect(find.text('Nearly booked'), findsOneWidget);
    expect(
      find.text('Pay by today, 8:00 PM, or the time is released.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Pay ₹399'));
    await tester.pumpAndSettle();
    expect(t.location, '/dates/$dateId/pay');
    expect(find.text('Date pass'), findsWidgets);
  });

  testWidgets('shows the price and when it comes back before paying', (
    tester,
  ) async {
    final t = app();
    await open(tester, t);
    expect(find.text('Total'), findsOneWidget);
    expect(
      find.textContaining('Refunded in full if you cancel'),
      findsOneWidget,
    );
    expect(
      find.text('Pay by 8:00 PM today, or the time is released.'),
      findsOneWidget,
    );
    expect(t.payments.calls, isEmpty);
  });

  testWidgets('is booked only once the server says so', (tester) async {
    final t = app();
    await open(tester, t);
    await tapPay(tester);
    // The checkout is done, the webhook is not.
    expect(find.text('Confirming your payment…'), findsOneWidget);
    expect(find.text("You're booked."), findsNothing);
    t.dates.card = card(bookedJson(paid: true));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text("You're booked."), findsWidgets);
    expect(t.payments.calls, ['createOrder $dateId']);
    expect(t.haptics.felt, contains('success'));
  });

  testWidgets('after half a minute says it is still confirming', (
    tester,
  ) async {
    final t = app();
    await open(tester, t);
    await tapPay(tester);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pumpAndSettle();
    expect(find.text('Still confirming'), findsOneWidget);
    expect(find.textContaining("won't be charged twice"), findsOneWidget);
    // The date behind still offers it; the sheet no longer does.
    expect(
      find.descendant(
        of: find.byType(MilaSheet),
        matching: find.text('Pay ₹399'),
      ),
      findsNothing,
    );
  });

  testWidgets('says when the time ran out meanwhile', (tester) async {
    final t = app();
    await open(tester, t);
    t.dates.card = card(cardJson('choose_slot'));
    await tapPay(tester);
    await tester.pumpAndSettle();
    expect(find.text('Time released'), findsOneWidget);
    expect(find.textContaining('5 to 7 working days'), findsOneWidget);
  });

  testWidgets('opened again after paying, says it is booked', (tester) async {
    // As after a reload on the way back from the UPI app.
    final t = app(date: bookedJson(paid: true));
    await open(tester, t);
    expect(find.text("You're booked."), findsWidgets);
    expect(find.text("There's nothing to do here."), findsNothing);
    expect(find.text('See your receipt'), findsOneWidget);
    expect(t.payments.calls, isEmpty);
  });

  testWidgets('a wait that is stopped still looks for the booking', (
    tester,
  ) async {
    final t = app();
    final checkout = Completer<CheckoutResult>();
    t.paymentSheet.pending = checkout;
    await open(tester, t);
    await tapPay(tester);
    // The server has booked it while the checkout still spins.
    t.dates.card = card(bookedJson(paid: true));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text("You're booked."), findsWidgets);
    expect(find.text('Pay ₹399'), findsNothing);
    checkout.complete(const CheckoutResult(CheckoutOutcome.dismissed));
    await tester.pumpAndSettle();
  });

  testWidgets('a closed checkout changes nothing', (tester) async {
    final t = app();
    t.paymentSheet.result = const CheckoutResult(CheckoutOutcome.dismissed);
    await open(tester, t);
    await tapPay(tester);
    await tester.pumpAndSettle();
    expect(find.text('Pay ₹399'), findsWidgets);
    expect(find.text('Payment failed'), findsNothing);
  });

  testWidgets('a payment page that will not open is not a failed payment', (
    tester,
  ) async {
    final t = app();
    t.paymentSheet.result = const CheckoutResult(CheckoutOutcome.unavailable);
    await open(tester, t);
    await tapPay(tester);
    await tester.pumpAndSettle();
    expect(find.text('Payment failed'), findsNothing);
    expect(find.textContaining("Couldn't open the payment page"), findsOne);
    expect(find.textContaining('5 to 7 working days'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(t.payments.calls, hasLength(2));
  });

  testWidgets('a failed payment can be tried again', (tester) async {
    final t = app();
    t.paymentSheet.result = const CheckoutResult(CheckoutOutcome.failed);
    await open(tester, t);
    await tapPay(tester);
    await tester.pumpAndSettle();
    expect(find.text('Payment failed'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(t.payments.calls, hasLength(2));
  });

  testWidgets("shows the server's reason when an order is refused", (
    tester,
  ) async {
    final t = app();
    await open(tester, t);
    t.payments.failWith = const RuleError(
      'payments_unavailable',
      message: "Payments aren't available right now.",
    );
    await tester.tap(find.text('Pay ₹399').last);
    await tester.pumpAndSettle();
    expect(find.text("Payments aren't available right now."), findsOneWidget);
  });

  testWidgets('cannot pay offline', (tester) async {
    final t = app();
    await open(tester, t);
    t.network.add(false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pay ₹399').last);
    await tester.pumpAndSettle();
    expect(t.payments.calls, isEmpty);
    expect(
      find.text("You're offline. Paying needs a connection."),
      findsOneWidget,
    );
  });

  testWidgets('a date confirmed with nothing to pay is said to be booked', (
    tester,
  ) async {
    final t = app(date: bookedJson());
    await open(tester, t);
    expect(find.text("You're booked."), findsWidgets);
    expect(
      find.text("Your date is confirmed. There's nothing to pay."),
      findsOneWidget,
    );
    expect(find.text("There's nothing to do here."), findsNothing);
  });

  testWidgets('says nothing about money when passes are off', (tester) async {
    final t = app(datePass: false);
    await open(tester, t);
    expect(find.text("There's nothing to do here."), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
    expect(t.payments.calls, isEmpty);
  });

  testWidgets('asks nothing of the member who does not pay', (tester) async {
    final t = app(date: heldJson('wait_for_payment', payer: 'other'));
    await open(tester, t);
    expect(find.text("There's nothing to do here."), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
  });

  group('the pay sheet fits', () {
    for (final device in Devices.all) {
      testWidgets('$device, at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final t = app();
        await open(tester, t, on: device);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
