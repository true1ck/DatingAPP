/// The member's dates, read again whenever the server says they changed.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';

/// The live channel, open while any date screen is. It fires on every change
/// and again after a reconnect, since Realtime never replays.
final Provider<void> _liveProvider = Provider.autoDispose<void>((ref) {
  final subscription = ref
      .watch(datesRepositoryProvider)
      .changes()
      .listen(
        (_) => ref.read(datesRevisionProvider.notifier).bump(),
        onError: (Object _) {},
      );
  ref.onDispose(() => unawaited(subscription.cancel()));
});

final FutureProvider<DateList> datesProvider =
    FutureProvider.autoDispose<DateList>((ref) {
      ref
        ..watch(_liveProvider)
        ..watch(datesRevisionProvider);
      return ref.watch(datesRepositoryProvider).dates();
    });

final FutureProviderFamily<DateCard, String> dateProvider = FutureProvider
    .autoDispose
    .family<DateCard, String>((ref, dateId) {
      ref
        ..watch(_liveProvider)
        ..watch(datesRevisionProvider);
      return ref
          .watch(datesRepositoryProvider)
          .date(dateId)
          .then((card) => catchUpOnPayments(ref, card));
    });

/// The times on offer. Read only while a date is choosing one.
final FutureProviderFamily<DateOptions, String> dateOptionsProvider =
    FutureProvider.autoDispose.family<DateOptions, String>((ref, dateId) {
      ref.watch(datesRevisionProvider);
      return ref.watch(datesRepositoryProvider).options(dateId);
    });

/// After a change made here: every date screen reads again, the tab badge and
/// reminders follow, and the caller waits for the new card.
Future<void> reloadDate(Ref ref, String dateId) async {
  ref.read(datesRevisionProvider.notifier).bump();
  unawaited(ref.read(badgesProvider.notifier).refresh());
  try {
    await ref.read(dateProvider(dateId).future);
  } on AppError {
    // The screen shows its own failure.
  }
}

/// What cancelling this date would cost, shown before it is confirmed.
final FutureProviderFamily<CancelWarning, String> cancelWarningProvider =
    FutureProvider.autoDispose.family<CancelWarning, String>(
      (ref, dateId) =>
          ref.watch(standingRepositoryProvider).cancelWarning(dateId),
    );
