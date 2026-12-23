import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';

/// How long after the last change the choices are saved.
const saveAfter = Duration(milliseconds: 600);

/// From this many people on, the server says how many a must rules out.
const countablePool = 20;

/// Above this share a must leaves very few people.
const narrowShare = 0.85;

final class PreferencesDraft {
  const new({
    required this.me,
    required this.chosen,
    this.impact,
    this.saving = false,
    this.saveError,
  });

  final OwnProfile me;

  /// What is on screen. An attribute that is not here doesn't matter.
  final Map<PreferenceAttribute, Preference> chosen;
  final PreferenceImpact? impact;
  final bool saving;
  final Object? saveError;

  Importance importance(PreferenceAttribute attribute) =>
      chosen[attribute]?.importance ?? Importance.none;

  PreferencesDraft copyWith({
    Map<PreferenceAttribute, Preference>? chosen,
    PreferenceImpact? impact,
    bool? saving,
    Object? saveError,
    bool clearError = false,
  }) => PreferencesDraft(
    me: me,
    chosen: chosen ?? this.chosen,
    impact: impact ?? this.impact,
    saving: saving ?? this.saving,
    saveError: clearError ? null : saveError ?? this.saveError,
  );
}

/// The age range offered first: five years either side of the member.
RangeValue defaultAges(String? birthDate, DateTime today) {
  final born = DateTime.tryParse(birthDate ?? '');
  if (born == null) return const RangeValue(21, 35);
  var age = today.year - born.year;
  if (today.month < born.month ||
      (today.month == born.month && today.day < born.day)) {
    age--;
  }
  return RangeValue((age - 5).clamp(21, 99), (age + 5).clamp(21, 99));
}

final AsyncNotifierProvider<PreferencesNotifier, PreferencesDraft>
preferencesProvider =
    AsyncNotifierProvider.autoDispose<PreferencesNotifier, PreferencesDraft>(
      PreferencesNotifier.new,
    );

class PreferencesNotifier extends AsyncNotifier<PreferencesDraft> {
  final _unsaved = <PreferenceAttribute, Preference>{};
  Timer? _debounce;
  Future<void>? _sending;

  @override
  Future<PreferencesDraft> build() async {
    ref.watch(sessionProvider.select((session) => session.userId));
    final repository = ref.watch(onboardingRepositoryProvider);
    _unsaved.clear();
    ref.onDispose(() {
      // A change made just before leaving is still saved.
      if ((_debounce?.isActive ?? false) && _unsaved.isNotEmpty) {
        unawaited(
          repository
              .savePreferences([..._unsaved.values])
              .then<void>(
                (_) {},
                onError: (Object e) => logError('preferences', e),
              ),
        );
      }
      _debounce?.cancel();
    });
    final (saved, me) = await (
      repository.preferences(),
      ref.watch(profileRepositoryProvider).me(),
    ).wait;
    final chosen = {
      for (final preference in saved) preference.attribute: preference,
    };
    if (!chosen.containsKey(PreferenceAttribute.age)) {
      final age = Preference(
        attribute: PreferenceAttribute.age,
        importance: Importance.nice,
        value: defaultAges(me.birthDate, ref.read(clockProvider)()),
      );
      chosen[PreferenceAttribute.age] = age;
      _unsaved[PreferenceAttribute.age] = age;
    }
    PreferenceImpact? impact;
    try {
      // Saving nothing answers with the numbers for what is already there.
      impact = await repository.savePreferences(const []);
    } on AppError catch (error) {
      logError('preference numbers', error);
    }
    return PreferencesDraft(me: me, chosen: chosen, impact: impact);
  }

  void put(Preference preference) {
    final now = state.value;
    if (now == null) return;
    _unsaved[preference.attribute] = preference;
    state = AsyncData(
      now.copyWith(
        chosen: {...now.chosen, preference.attribute: preference},
        clearError: true,
      ),
    );
    _debounce?.cancel();
    _debounce = Timer(saveAfter, () => unawaited(save()));
  }

  /// Sends what the server doesn't have yet. False if it couldn't.
  Future<bool> save() async {
    _debounce?.cancel();
    // One save at a time, so an older one can't land on top of a newer one.
    while (_sending != null) {
      await _sending;
    }
    final now = state.value;
    if (now == null || _unsaved.isEmpty) return now != null;
    final sent = {..._unsaved};
    final done = Completer<void>();
    _sending = done.future;
    state = AsyncData(now.copyWith(saving: true, clearError: true));
    try {
      final impact = await ref
          .read(onboardingRepositoryProvider)
          .savePreferences([...sent.values]);
      _unsaved.removeWhere((key, value) => identical(sent[key], value));
      if (ref.mounted) {
        state = AsyncData(
          state.requireValue.copyWith(impact: impact, saving: false),
        );
      }
      return true;
    } on AppError catch (error) {
      if (ref.mounted) {
        state = AsyncData(
          state.requireValue.copyWith(saving: false, saveError: error),
        );
      }
      return false;
    } finally {
      _sending = null;
      done.complete();
    }
  }
}
