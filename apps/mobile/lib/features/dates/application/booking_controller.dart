/// Choosing, confirming and letting go of a café time.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/dates/application/dates_providers.dart';

enum BookingAction { book, release, newTimes }

final class BookingState {
  const new({
    this.selectedSlot,
    this.busy,
    this.problem,
    this.newTimes = false,
    this.noMoreTimes = false,
    this.released = false,
  });

  final String? selectedSlot;

  /// What is on its way to the server.
  final BookingAction? busy;

  /// The last refusal, shown until the next tap.
  final AppError? problem;

  /// Other times were just offered.
  final bool newTimes;

  /// There are no other times to ask for.
  final bool noMoreTimes;

  /// A time the other person had agreed to was just let go.
  final bool released;
}

final NotifierProviderFamily<BookingController, BookingState, String>
bookingProvider = NotifierProvider.autoDispose
    .family<BookingController, BookingState, String>(BookingController.new);

class BookingController extends Notifier<BookingState> {
  new(this.dateId);

  final String dateId;

  @override
  BookingState build() => const BookingState();

  void select(String slotId) => state = BookingState(
    selectedSlot: slotId,
    noMoreTimes: state.noMoreTimes,
    newTimes: state.newTimes,
    released: state.released,
  );

  /// Holds a time, or confirms the one the other person picked. Null when it
  /// was refused; [BookingState.problem] says why.
  Future<BookResult?> book(String slotId, {required bool firstToPick}) async {
    final result = await _run(
      BookingAction.book,
      () => ref.read(datesRepositoryProvider).book(dateId, slotId),
    );
    if (result != null) {
      ref.read(analyticsProvider).track(AnalyticsEvent.slotPicked, {
        'is_first_picker': firstToPick,
      });
    }
    return result;
  }

  /// Lets the held time go. [say] leaves a word on the screen that it went.
  Future<void> release({bool say = false}) async {
    var went = false;
    await _run(BookingAction.release, () async {
      await ref.read(datesRepositoryProvider).releaseSlot(dateId);
      went = true;
    });
    if (went && say && ref.mounted) {
      state = BookingState(noMoreTimes: state.noMoreTimes, released: true);
    }
  }

  Future<void> requestNewTimes() async {
    final result = await _run(
      BookingAction.newTimes,
      () => ref.read(datesRepositoryProvider).requestNewTimes(dateId),
    );
    if (result != null && ref.mounted) {
      state = const BookingState(newTimes: true);
    }
  }

  Future<T?> _run<T>(BookingAction action, Future<T> Function() call) async {
    if (state.busy != null) return null;
    final before = state;
    state = BookingState(
      selectedSlot: before.selectedSlot,
      busy: action,
      noMoreTimes: before.noMoreTimes,
    );
    final keepAlive = ref.keepAlive();
    try {
      final value = await call();
      await reloadDate(ref, dateId);
      if (ref.mounted) {
        state = BookingState(noMoreTimes: before.noMoreTimes);
      }
      return value;
    } on AppError catch (error) {
      // After a refusal the server's state has usually moved on: show it,
      // with the reason. Without a connection there is nothing new to read.
      if (error is RuleError) await reloadDate(ref, dateId);
      if (ref.mounted) {
        state = BookingState(
          problem: error,
          noMoreTimes: before.noMoreTimes || error.code == 'no_more_offers',
        );
      }
      return null;
    } finally {
      keepAlive.close();
    }
  }
}
