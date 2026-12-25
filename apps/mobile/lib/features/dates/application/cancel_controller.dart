/// Cancelling a date, with the refund the member was shown.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/data/standing.dart';
import 'package:mila/features/dates/application/dates_providers.dart';

final class CancelState {
  const new({this.busy = false, this.problem});

  final bool busy;
  final AppError? problem;
}

final NotifierProviderFamily<CancelController, CancelState, String>
cancelProvider = NotifierProvider.autoDispose
    .family<CancelController, CancelState, String>(CancelController.new);

class CancelController extends Notifier<CancelState> {
  new(this.dateId);

  final String dateId;

  @override
  CancelState build() => const CancelState();

  /// True once the date is cancelled. `refund_changed` leaves it standing and
  /// reads the card again, so the new rule is what gets confirmed next.
  Future<bool> cancel(DateCard card, {String? reason}) async {
    if (state.busy) return false;
    state = const CancelState(busy: true);
    final keepAlive = ref.keepAlive();
    try {
      final trimmed = reason?.trim() ?? '';
      final result = await ref
          .read(datesRepositoryProvider)
          .cancel(
            dateId,
            expectedRefund: card.cancelPolicy.refundIfICancelNow,
            reason: trimmed.isEmpty ? null : trimmed,
          );
      final start = card.slot?.startsAt;
      ref.read(analyticsProvider).track(AnalyticsEvent.dateCancelled, {
        'by': 'me',
        if (start != null)
          'hours_before': start.difference(ref.read(clockProvider)()).inHours,
        'refund': result.refund.wire,
      });
      await reloadDate(ref, dateId);
      if (ref.mounted) {
        ref.invalidate(standingProvider);
        state = const CancelState();
      }
      return true;
    } on AppError catch (error) {
      if (error is RuleError) await reloadDate(ref, dateId);
      if (ref.mounted) state = CancelState(problem: error);
      return false;
    } finally {
      keepAlive.close();
    }
  }
}
