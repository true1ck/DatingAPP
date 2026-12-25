/// What the pages under You read.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';

final FutureProvider<OwnProfile> meProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(profileRepositoryProvider).me(),
);

/// Until when a missed date keeps new introductions paused, or null.
final FutureProvider<DateTime?> missedPauseProvider =
    FutureProvider.autoDispose(
      (ref) async =>
          (await ref.watch(introsRepositoryProvider).week()).pausedUntil,
    );

final FutureProvider<List<OwnPhoto>> myPhotosProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(profileRepositoryProvider).photos(),
    );

final FutureProvider<List<InviteRecord>> invitesProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(accountRepositoryProvider).invites(),
    );

final FutureProvider<MemberEmail> myEmailProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(accountRepositoryProvider).myEmail(),
);

final FutureProvider<NotificationSettings> notificationSettingsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(accountRepositoryProvider).notificationSettings(),
    );

final FutureProvider<List<ConsentRecord>> consentsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(consentRepositoryProvider).consents(),
    );

/// The latest export request, or null if none was made.
final FutureProvider<ExportStatus?> exportProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(accountRepositoryProvider).exportStatus(),
);

final FutureProvider<List<BlockedMember>> blocksProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(safetyRepositoryProvider).blocks(),
    );

/// What the member has written to Mila, with the answers.
final FutureProvider<List<SupportThread>> supportThreadsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(accountRepositoryProvider).supportThreads(),
    );

final FutureProvider<List<MyReport>> reportsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(safetyRepositoryProvider).myReports(),
    );

/// Payments, newest first, without checkouts that were only opened.
final FutureProviderFamily<Receipt, String> receiptProvider = FutureProvider
    .autoDispose
    .family<Receipt, String>(
      (ref, paymentId) =>
          ref.watch(paymentsRepositoryProvider).receipt(paymentId),
    );

final FutureProvider<List<PaymentRecord>> receiptsProvider =
    FutureProvider.autoDispose(
      (ref) async => [
        for (final payment
            in await ref.watch(paymentsRepositoryProvider).history())
          if (payment.status != PaymentStatus.created) payment,
      ],
    );

const _pageSize = 30;

@immutable
final class Updates {
  const new(
    this.items, {
    this.more = false,
    this.loadingMore = false,
    this.moreError,
  });

  final List<NotificationItem> items;

  /// There may be older ones.
  final bool more;
  final bool loadingMore;
  final AppError? moreError;
}

final AsyncNotifierProvider<UpdatesNotifier, Updates> updatesProvider =
    AsyncNotifierProvider.autoDispose(UpdatesNotifier.new);

class UpdatesNotifier extends AsyncNotifier<Updates> {
  @override
  Future<Updates> build() async {
    final repository = ref.watch(accountRepositoryProvider);
    final items = await repository.notifications();
    // What was new stays marked on this visit.
    if (items.any((item) => !item.read)) unawaited(_markRead());
    return Updates(items, more: items.length >= _pageSize);
  }

  Future<void> _markRead() async {
    final repository = ref.read(accountRepositoryProvider);
    final badges = ref.read(badgesProvider.notifier);
    try {
      await repository.markNotificationsRead();
      await badges.refresh();
    } on AppError catch (error) {
      logError('marking updates read', error.code);
    }
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.loadingMore || !current.more) return;
    state = AsyncData(Updates(current.items, more: true, loadingMore: true));
    final result = await Result.guard(
      () => ref
          .read(accountRepositoryProvider)
          .notifications(before: current.items.last.at),
    );
    if (!ref.mounted) return;
    state = AsyncData(switch (result) {
      Ok(:final value) => Updates([
        ...current.items,
        ...value,
      ], more: value.length >= _pageSize),
      Failed(:final error) => Updates(
        current.items,
        more: true,
        moreError: error,
      ),
    });
  }
}

/// The dates and people of the safety screen, which works while a new notice
/// waits.
final FutureProvider<DateList> safetyDatesProvider = FutureProvider.autoDispose(
  (ref) {
    ref.watch(datesRevisionProvider);
    return ref.watch(datesRepositoryProvider).dates();
  },
);

final FutureProvider<List<SafetyPerson>> reportableProvider =
    FutureProvider.autoDispose((ref) {
      ref.watch(datesRevisionProvider);
      return ref.watch(safetyRepositoryProvider).reportable();
    });
