/// The date the screen is about, and whether it is shared with a friend.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';

/// With no connection, the saved list answers for a date that was never opened
/// on this phone before.
final FutureProviderFamily<DateCard, String> dateDayProvider = FutureProvider
    .autoDispose
    .family<DateCard, String>((ref, dateId) async {
      ref.watch(datesRevisionProvider);
      final repository = ref.watch(datesRepositoryProvider);
      try {
        return await repository.date(dateId);
      } on NetworkError {
        final list = await repository.dates();
        for (final date in [...list.upcoming, ...list.past]) {
          if (date.dateId == dateId) return date;
        }
        rethrow;
      }
    });

/// When the live share link stops working, or null if nothing is shared.
final FutureProviderFamily<DateTime?, String> sharedUntilProvider =
    FutureProvider.autoDispose.family<DateTime?, String>(
      (ref, dateId) => ref.watch(safetyRepositoryProvider).sharedUntil(dateId),
    );
