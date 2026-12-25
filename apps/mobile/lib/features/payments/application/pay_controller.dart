/// Paying a date pass. The phone never decides that money arrived: after the
/// checkout closes it reads the date until the server has moved it on.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';

enum PayPhase {
  ready,

  /// Creating the order.
  creating,

  /// The checkout is open, or the UPI app is.
  checkout,

  /// Reading the date until it leaves `pay`.
  confirming,

  /// The date is booked.
  paid,

  /// Still unconfirmed after half a minute; a notification will follow.
  pending,

  /// The checkout said it did not go through.
  failed,

  /// The payment page could not be opened.
  unopened,

  /// The held time ran out.
  released,
}

final class PayState {
  const new([this.phase = PayPhase.ready, this.problem]);

  final PayPhase phase;
  final AppError? problem;
}

/// The date being paid for.
final FutureProviderFamily<DateCard, String> payDateProvider = FutureProvider
    .autoDispose
    .family<DateCard, String>((ref, dateId) {
      ref.watch(datesRevisionProvider);
      return ref
          .watch(datesRepositoryProvider)
          .date(dateId)
          .then((card) => catchUpOnPayments(ref, card));
    });

final NotifierProviderFamily<PayController, PayState, String> payProvider =
    NotifierProvider.autoDispose.family<PayController, PayState, String>(
      PayController.new,
    );

const _every = Duration(seconds: 2);
const _polls = 15;

class PayController extends Notifier<PayState> {
  new(this.dateId);

  final String dateId;

  /// Kept across retries, so a repeated create returns the same order.
  String? _key;
  Timer? _timer;

  /// Moves on when the member stops waiting.
  int _attempt = 0;

  @override
  PayState build() {
    ref.onDispose(() => _timer?.cancel());
    return const PayState();
  }

  Future<void> pay() async {
    switch (state.phase) {
      case PayPhase.creating || PayPhase.checkout || PayPhase.confirming:
        return;
      case _:
    }
    final attempt = ++_attempt;
    state = const PayState(PayPhase.creating);
    final PaymentOrder order;
    try {
      order = await ref
          .read(paymentsRepositoryProvider)
          .createOrder(dateId, idempotencyKey: _key ??= newId());
    } on AppError catch (error) {
      if (ref.mounted) await _refused(error);
      return;
    }
    if (!ref.mounted || attempt != _attempt) return;
    _track(AnalyticsEvent.paymentStarted, order);
    state = const PayState(PayPhase.checkout);
    final result = await ref.read(paymentSheetProvider).open(order);
    if (!ref.mounted) return;
    // A finished checkout is checked even if the member stopped waiting.
    if (result.outcome == CheckoutOutcome.finished) {
      await _confirm(order);
    } else if (result.outcome == CheckoutOutcome.unavailable) {
      if (attempt == _attempt) state = const PayState(PayPhase.unopened);
    } else if (attempt == _attempt) {
      final failed = result.outcome == CheckoutOutcome.failed;
      if (failed) _track(AnalyticsEvent.paymentFailed, order);
      await _settle(order, failed ? PayPhase.failed : PayPhase.ready);
    }
  }

  /// "Cancel" while waiting for the UPI app. The money may have arrived all
  /// the same, so the date is read once.
  Future<void> stopWaiting() async {
    if (state.phase != PayPhase.checkout) return;
    final attempt = ++_attempt;
    state = const PayState();
    final card = await _read();
    if (!ref.mounted || attempt != _attempt) return;
    if (card != null && card.step != DateStep.pay) _done(card, null);
  }

  Future<void> _refused(AppError error) async {
    switch (error) {
      case RuleError(code: 'already_paid'):
        await _confirm(null);
      case RuleError(code: 'hold_expired'):
        _moved();
        state = const PayState(PayPhase.released);
      case RuleError(code: 'nothing_to_pay' || 'not_payer'):
        _moved();
        state = PayState(PayPhase.ready, error);
      case _:
        state = PayState(PayPhase.ready, error);
    }
  }

  Future<DateCard?> _read() async {
    try {
      return await ref.read(datesRepositoryProvider).date(dateId);
    } on AppError {
      return null;
    }
  }

  /// One look: money can leave a UPI app even when the checkout was closed.
  Future<void> _settle(PaymentOrder order, PayPhase otherwise) async {
    final card = await _read();
    if (!ref.mounted) return;
    if (card != null && card.step != DateStep.pay) return _done(card, order);
    state = PayState(otherwise);
  }

  Future<void> _confirm(PaymentOrder? order) async {
    state = const PayState(PayPhase.confirming);
    for (var i = 0; ; i++) {
      final card = await _read();
      if (!ref.mounted) return;
      if (card != null && card.step != DateStep.pay) return _done(card, order);
      if (i == _polls) break;
      final pause = Completer<void>();
      _timer = Timer(_every, pause.complete);
      await pause.future;
      if (!ref.mounted) return;
    }
    state = const PayState(PayPhase.pending);
  }

  void _done(DateCard card, PaymentOrder? order) {
    final booked = switch (card.step) {
      DateStep.booked ||
      DateStep.today ||
      DateStep.feedbackDue ||
      DateStep.completed ||
      DateStep.noShow => true,
      _ => false,
    };
    if (booked && order != null) {
      _track(AnalyticsEvent.paymentSucceeded, order);
      ref.read(hapticsProvider).success();
    }
    _moved();
    state = PayState(booked ? PayPhase.paid : PayPhase.released);
  }

  void _moved() {
    ref.read(datesRevisionProvider.notifier).bump();
    unawaited(ref.read(badgesProvider.notifier).refresh());
  }

  void _track(AnalyticsEvent event, PaymentOrder order) => ref
      .read(analyticsProvider)
      .track(event, {'amount_paise': order.amountPaise, 'method': 'razorpay'});
}
