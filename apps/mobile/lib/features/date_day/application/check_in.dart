/// Check-in answers on their way to the server. An answer given with no
/// connection is kept, on the phone too, and sent until it arrives.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';

@immutable
final class CheckinState {
  const new({
    this.waiting = const [],
    this.retrying = false,
    this.sent,
    this.refusal,
  });

  /// Not on the server yet, oldest first.
  final List<CheckinAnswer> waiting;

  /// Sending has failed at least once and will be tried again.
  final bool retrying;

  /// What the server last took.
  final CheckinResult? sent;

  /// Why the server would not take the last answer.
  final AppError? refusal;

  bool get helpWaiting => waiting.contains(CheckinAnswer.needHelp);
}

final checkinProvider =
    NotifierProvider<CheckinNotifier, Map<String, CheckinState>>(
      CheckinNotifier.new,
    );

class CheckinNotifier extends Notifier<Map<String, CheckinState>> {
  static const _delays = [2, 5, 10, 20, 30];

  final _timers = <String, Timer>{};
  final _attempts = <String, int>{};
  final _busy = <String>{};

  @override
  Map<String, CheckinState> build() {
    // Another member on this device starts again.
    ref.watch(sessionProvider.select((session) => session.userId));
    ref.listen(connectivityProvider, (_, online) {
      if (online) _retryAll();
    });
    final lifecycle = AppLifecycleListener(onResume: _retryAll);
    ref.onDispose(() {
      lifecycle.dispose();
      for (final timer in _timers.values) {
        timer.cancel();
      }
      _timers.clear();
      _busy.clear();
    });
    return const {};
  }

  static String _key(String dateId) => 'checkin:$dateId';

  CheckinState _of(String dateId) => state[dateId] ?? const CheckinState();

  void _put(String dateId, CheckinState value) =>
      state = {...state, dateId: value};

  /// Picks up answers still waiting from the last time the app ran.
  Future<void> restore(String dateId) async {
    if (_of(dateId).waiting.isNotEmpty) return;
    Object? saved;
    try {
      saved = await ref.read(offlineCacheProvider).get(_key(dateId));
    } on Exception catch (error) {
      logError('saved check-in', error);
      return;
    }
    if (!ref.mounted || _of(dateId).waiting.isNotEmpty) return;
    final answers = [
      for (final value in asStrings(saved))
        ?wireOrNull(CheckinAnswer.values, value),
    ];
    if (answers.isEmpty) return;
    _put(dateId, CheckinState(waiting: answers, sent: _of(dateId).sent));
    await _send(dateId);
  }

  Future<void> answer(String dateId, CheckinAnswer answer) async {
    final current = _of(dateId);
    // A request for help is never replaced, and goes ahead of older answers
    // that it overtakes. A later "okay" follows it.
    final help = current.waiting.contains(CheckinAnswer.needHelp);
    final waiting = [
      if (help) CheckinAnswer.needHelp,
      if (!(help && answer == CheckinAnswer.needHelp)) answer,
    ];
    _put(dateId, CheckinState(waiting: waiting, sent: current.sent));
    _attempts[dateId] = 0;
    _track(answer);
    await _save(dateId);
    await _send(dateId);
  }

  void _track(CheckinAnswer answer) => ref.read(analyticsProvider).track(
    AnalyticsEvent.checkinAnswered,
    {'answer': answer.wire},
  );

  Future<void> _save(String dateId) async {
    try {
      final cache = ref.read(offlineCacheProvider);
      final waiting = _of(dateId).waiting;
      if (waiting.isEmpty) {
        await cache.remove(_key(dateId));
      } else {
        await cache.put(_key(dateId), [for (final a in waiting) a.wire]);
      }
    } on Exception catch (error) {
      // The answer is still sent; it is only not kept over a restart.
      logError('saving a check-in', error);
    }
  }

  Future<void> _send(String dateId) async {
    if (!_busy.add(dateId)) return;
    _timers.remove(dateId)?.cancel();
    var delivered = false;
    try {
      while (_of(dateId).waiting.isNotEmpty) {
        final next = _of(dateId).waiting.first;
        final result = await Result.guard(
          () => ref.read(safetyRepositoryProvider).checkin(dateId, next),
        );
        if (!ref.mounted) return;
        final now = _of(dateId);
        // The queue may have been rebuilt while this one was on its way.
        final rest = [
          for (final (index, answer) in now.waiting.indexed)
            if (!(index == 0 && answer == next)) answer,
        ];
        switch (result) {
          case Ok(:final value):
            delivered = true;
            _attempts[dateId] = 0;
            _put(dateId, CheckinState(waiting: rest, sent: value));
          case Failed(:final error) when error.retryable:
            _put(
              dateId,
              CheckinState(
                waiting: now.waiting,
                retrying: true,
                sent: now.sent,
              ),
            );
            _later(dateId);
            return;
          case Failed(:final error):
            _put(
              dateId,
              CheckinState(waiting: rest, sent: now.sent, refusal: error),
            );
        }
        await _save(dateId);
        if (!ref.mounted) return;
      }
    } finally {
      _busy.remove(dateId);
    }
    // An answered check-in needs no reminder on this phone.
    if (delivered) unawaited(ref.read(badgesProvider.notifier).refresh());
  }

  void _later(String dateId) {
    final attempt = _attempts[dateId] ?? 0;
    _attempts[dateId] = attempt + 1;
    final seconds = _delays[attempt.clamp(0, _delays.length - 1)];
    _timers[dateId]?.cancel();
    _timers[dateId] = Timer(
      Duration(seconds: seconds),
      () => unawaited(_send(dateId)),
    );
  }

  void _retryAll() {
    for (final dateId in [..._timers.keys]) {
      unawaited(_send(dateId));
    }
  }
}
