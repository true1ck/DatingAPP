/// This week's introductions, kept fresh, and what a member can do with them.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/session.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/data/standing.dart';

/// Notes typed under a yes and not sent yet, by introduction: a sheet closed
/// by a stray tap gives its words back.
final noteDraftsProvider = Provider<Map<String, String>>((ref) {
  ref.watch(sessionProvider.select((session) => session.userId));
  return {};
});

final weekProvider = AsyncNotifierProvider<WeekNotifier, WeekIntros>(
  WeekNotifier.new,
);

class WeekNotifier extends AsyncNotifier<WeekIntros> {
  Future<void>? _reading;
  bool _again = false;

  @override
  Future<WeekIntros> build() async {
    // Another member on this device starts again.
    ref.watch(sessionProvider.select((session) => session.userId));
    // Refused while asked to agree again: read again once they have.
    ref.watch(sessionProvider.select((session) => session.heldForNotice));
    // A block, a report or a pause made on another screen.
    ref.listen(listsStaleProvider, (_, _) => unawaited(refresh()));
    final repository = ref.watch(introsRepositoryProvider);
    final changes = repository.changes().listen(
      (_) => unawaited(refresh()),
      onError: (Object error) => logError('introduction changes', error),
    );
    final lifecycle = AppLifecycleListener(
      onResume: () => unawaited(refresh()),
    );
    ref.onDispose(() {
      unawaited(changes.cancel());
      lifecycle.dispose();
    });
    final week = await repository.week();
    _keepProfiles(week);
    return week;
  }

  /// Reads the week again. What is on screen stays there if it fails. Calls
  /// made while one is running are answered by one more read after it.
  Future<void> refresh() {
    _again = true;
    return _reading ??= _drain().whenComplete(() => _reading = null);
  }

  Future<void> _drain() async {
    while (_again) {
      _again = false;
      try {
        final week = await ref.read(introsRepositoryProvider).week();
        if (!ref.mounted) return;
        state = AsyncData(week);
        _keepProfiles(week);
        ref.invalidate(standingProvider);
      } on AppError catch (error, stack) {
        if (!ref.mounted) return;
        state = AsyncError(error, stack);
      }
    }
  }

  /// Reads the profiles behind the live introductions, which also saves them
  /// for reading with no connection.
  void _keepProfiles(WeekIntros week) {
    final repository = ref.read(introsRepositoryProvider);
    for (final intro in week.intros) {
      if (!intro.isLive) continue;
      unawaited(
        repository
            .profile(intro.other.id)
            .then<void>((_) {})
            .catchError((Object error) => logError('keeping a profile', error)),
      );
    }
  }

  /// The reveal was opened: it does not come back, on any device.
  Future<void> seen(Reveal reveal) async {
    ref.read(openedDropProvider.notifier).open(reveal.runId);
    final week = state.value;
    final at = week?.lastDrop?.at;
    ref.read(analyticsProvider).track(AnalyticsEvent.dropOpened, {
      'intro_count': reveal.introIds.length,
      if (at != null) 'minutes_after_drop': _since(at).inMinutes,
    });
    try {
      await ref.read(introsRepositoryProvider).markDropSeen(reveal.runId);
    } on AppError catch (error) {
      // The server keeps the reveal; the next start tries again.
      logError('mark drop seen', error);
      return;
    }
    await refresh();
  }

  Duration _since(DateTime at) => ref.read(clockProvider)().difference(at);

  Future<Result<IntroAnswer>> sayYes(
    Intro intro,
    YesTarget target,
    String? note,
  ) async {
    final result = await Result.guard(
      () => ref
          .read(introsRepositoryProvider)
          .sayYes(intro.introId, target, note),
    );
    if (result case Ok(:final value)) {
      _answered(intro, {
        'kind': ResponseKind.yes.wire,
        'target_type': target.type.wire,
        'has_note': note != null,
      }, value.status);
    }
    // Also after a refusal: it says the introduction is not as shown.
    await refresh();
    return result;
  }

  Future<Result<IntroAnswer>> pass(Intro intro, PassReason reason) async {
    final result = await Result.guard(
      () => ref.read(introsRepositoryProvider).pass(intro.introId, reason),
    );
    if (result case Ok(:final value)) {
      _answered(intro, {
        'kind': ResponseKind.pass.wire,
        'pass_reason': reason.wire,
      }, value.status);
    }
    await refresh();
    return result;
  }

  void _answered(
    Intro intro,
    Map<String, Object?> properties,
    IntroStatus status,
  ) {
    final analytics = ref.read(analyticsProvider)
      ..track(AnalyticsEvent.introAnswered, {
        ...properties,
        'hours_to_answer': _since(intro.sentAt).inHours,
      });
    if (status == IntroStatus.mutual) {
      analytics.track(AnalyticsEvent.introMutual, {
        'intro_id': intro.introId,
        'source': intro.source.wire,
      });
    }
  }

  /// Ends a pause from the Intros tab.
  Future<Result<void>> resume() async {
    final result = await Result.guard<void>(() async {
      await ref.read(accountRepositoryProvider).setPause(paused: false);
      ref.read(analyticsProvider).track(AnalyticsEvent.unpaused, {
        'reason': 'member',
      });
      await ref.read(sessionProvider.notifier).refresh();
    });
    await refresh();
    return result;
  }
}

extension IntroNow on Intro {
  /// Still on the table: to answer, waiting, or matched.
  bool get isLive =>
      status == IntroStatus.open ||
      status == IntroStatus.waiting ||
      status == IntroStatus.mutual;
}

extension WeekLookup on WeekIntros {
  Intro? byId(String introId) =>
      intros.where((intro) => intro.introId == introId).firstOrNull;
}

/// The drop opened on this device, so the reveal is not shown again while the
/// server has not heard.
final openedDropProvider = NotifierProvider<OpenedDropNotifier, String?>(
  OpenedDropNotifier.new,
);

class OpenedDropNotifier extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(sessionProvider.select((session) => session.userId));
    return null;
  }

  // ignore: use_setters_to_change_properties, reads as an event at the caller.
  void open(String runId) => state = runId;
}

/// Open while a mutual introduction is on screen. It is not rebuilt by what it
/// bumps: the channel says "connected" as it opens, which would reopen it for
/// ever.
final Provider<void> _datesLive = Provider.autoDispose<void>((ref) {
  final changes = ref
      .watch(datesRepositoryProvider)
      .changes()
      .listen(
        (_) => ref.read(datesRevisionProvider.notifier).bump(),
        onError: (Object error) => logError('date changes', error),
      );
  ref.onDispose(() => unawaited(changes.cancel()));
});

/// The dates behind the mutual introductions, by introduction. An introduction
/// stays "mutual" for good, so what to offer for one comes from its date.
final FutureProvider<Map<String, DateCard>> introDatesProvider =
    FutureProvider.autoDispose<Map<String, DateCard>>((ref) async {
      ref
        ..watch(_datesLive)
        ..watch(datesRevisionProvider)
        // A new mutual yes has a new date behind it.
        ..watch(
          weekProvider.select(
            (week) => [
              for (final intro in week.value?.intros ?? const <Intro>[])
                if (intro.status == IntroStatus.mutual) intro.introId,
            ].join(),
          ),
        );
      final list = await ref.watch(datesRepositoryProvider).dates();
      return {
        for (final date in [...list.upcoming, ...list.past]) date.introId: date,
      };
    });

extension MatchedDates on Map<String, DateCard> {
  /// Whether there is still something to do about [intro].
  bool stillOn(Intro intro) =>
      intro.isLive && !(this[intro.introId]?.isOver ?? false);
}

/// Another person's profile. The key changes when what may be seen can have
/// changed: their yes unlocks private photos.
final FutureProviderFamily<
  PublicProfile,
  ({String userId, IntroStatus status, bool theirYes})
>
personProvider = FutureProvider.autoDispose
    .family<
      PublicProfile,
      ({String userId, IntroStatus status, bool theirYes})
    >((ref, key) => ref.watch(introsRepositoryProvider).profile(key.userId));

extension ProfileKey on Intro {
  ({String userId, IntroStatus status, bool theirYes}) get profileKey =>
      (userId: other.id, status: status, theirYes: theirYesHint != null);
}

/// The name of the member's own city, if it is known.
final FutureProvider<String?> cityNameProvider =
    FutureProvider.autoDispose<String?>((ref) async {
      final me = await ref.watch(profileRepositoryProvider).me();
      final cities = await ref.watch(citiesProvider.future);
      return cities.where((city) => city.code == me.cityCode).firstOrNull?.name;
    });
