import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/funnel.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/preferences/application/preferences.dart';
import 'package:mila/features/preferences/presentation/preference_editors.dart';
import 'package:mila/features/preferences/presentation/preference_text.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The order the rows are shown in.
const List<PreferenceAttribute> _order = [
  PreferenceAttribute.age,
  PreferenceAttribute.intent,
  PreferenceAttribute.travelMinutes,
  PreferenceAttribute.smoking,
  PreferenceAttribute.drinking,
  PreferenceAttribute.diet,
  PreferenceAttribute.children,
  PreferenceAttribute.religion,
  PreferenceAttribute.languages,
  PreferenceAttribute.height,
];

/// What matters in the other person: the last step of the interview, and later
/// a page under You.
class PreferencesScreen extends ConsumerStatefulWidget {
  const new({this.editing = false, super.key});

  final bool editing;

  @override
  ConsumerState<PreferencesScreen> createState() => _PreferencesScreenState();
}

class _PreferencesScreenState extends ConsumerState<PreferencesScreen> {
  bool _busy = false;
  Object? _error;

  Future<void> _edit(
    PreferencesDraft draft,
    PreferenceAttribute attribute, {
    Importance? importance,
  }) async {
    final current = draft.chosen[attribute];
    final value = await editValue(
      context,
      attribute: attribute,
      value: current?.value,
      ages: defaultAges(draft.me.birthDate, ref.read(clockProvider)()),
    );
    if (value == null || !mounted) return;
    final kept = current?.importance ?? Importance.none;
    ref
        .read(preferencesProvider.notifier)
        .put(
          Preference(
            attribute: attribute,
            importance:
                importance ??
                (kept == Importance.none ? Importance.nice : kept),
            value: value,
          ),
        );
  }

  void _setImportance(
    PreferencesDraft draft,
    PreferenceAttribute attribute,
    Importance importance,
  ) {
    final current = draft.chosen[attribute];
    if (current == null) {
      // Nothing to require yet: ask what, first.
      if (importance != Importance.none) {
        unawaited(_edit(draft, attribute, importance: importance));
      }
      return;
    }
    ref
        .read(preferencesProvider.notifier)
        .put(
          Preference(
            attribute: attribute,
            importance: importance,
            value: current.value,
          ),
        );
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await ref.read(preferencesProvider.notifier).save()) return;
      final userId = ref.read(sessionProvider).userId;
      final funnel = ref.read(funnelProvider);
      await ref.read(onboardingRepositoryProvider).submitInterview();
      if (userId != null) unawaited(funnel.interviewCompleted(userId));
      if (mounted) await goToNextStep(context, ref);
    } on RuleError catch (error) {
      if (error.code != 'incomplete' ||
          error.fields.every((field) => field == 'preferences')) {
        if (mounted) setState(() => _error = error);
        return;
      }
      // Something earlier is unanswered; the server knows which screen.
      try {
        if (mounted) await goToNextStep(context, ref);
      } on AppError catch (reload) {
        if (mounted) setState(() => _error = reload);
      }
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _back() async {
    if (widget.editing) {
      context.canPop() ? context.pop() : context.go(Paths.you);
      return;
    }
    var written = 0;
    var quick = 0;
    try {
      for (final question
          in await ref.read(onboardingRepositoryProvider).questions()) {
        question.kind == QuestionKind.written ? written++ : quick++;
      }
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
      return;
    }
    if (!mounted) return;
    context.go(written > 0 ? Paths.written(written) : Paths.interview(quick));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final loaded = ref.watch(preferencesProvider);
    final draft = loaded.value;
    final error = _error ?? draft?.saveError;

    return PopScope(
      canPop: widget.editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: MilaScaffold(
        onBack: () => unawaited(_back()),
        backLabel: l10n.preferencesBack,
        footer: draft == null
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          errorText(error, l10n),
                          style: context.type.small.copyWith(
                            color: context.colors.danger,
                          ),
                        ),
                      ),
                    ),
                  if (!widget.editing)
                    MilaButton(
                      label: l10n.preferencesContinue,
                      loading: _busy,
                      onPressed: () => unawaited(_submit()),
                    )
                  else if (draft.saveError != null)
                    MilaButton(
                      label: l10n.coreRetry,
                      loading: draft.saving,
                      onPressed: () => unawaited(
                        ref.read(preferencesProvider.notifier).save(),
                      ),
                    ),
                ],
              ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(
              title: l10n.preferencesTitle,
              subtitle: l10n.preferencesHelp,
            ),
            const SizedBox(height: 16),
            if (draft == null)
              if (loaded.hasError)
                ErrorBlock(
                  message: errorText(loaded.error!, l10n),
                  retryLabel: l10n.coreRetry,
                  onRetry: () => ref.invalidate(preferencesProvider),
                )
              else
                SkeletonRows(semanticLabel: l10n.preferencesLoading)
            else ...[
              _pool(context, draft),
              const SizedBox(height: 8),
              for (final attribute in _order) _row(context, draft, attribute),
            ],
          ],
        ),
      ),
    );
  }

  Widget _pool(BuildContext context, PreferencesDraft draft) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final impact = draft.impact;
    final cities = ref.watch(citiesProvider).value ?? const <City>[];
    final city =
        [
          for (final city in cities)
            if (city.code == draft.me.cityCode) city.name,
        ].firstOrNull ??
        l10n.preferencesYourCity;
    final pool = impact?.poolSize;
    final line = impact == null
        ? null
        : pool == null || pool < countablePool
        ? l10n.preferencesTooFew(city)
        : l10n.preferencesPool(pool, city);
    final matching = impact?.matching;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (line != null)
            Text(line, style: type.bodyStrong.copyWith(color: colors.ink)),
          if (matching != null)
            Text(
              l10n.preferencesMatching(matching),
              style: type.small.copyWith(color: colors.ink2),
            ),
          Text(
            draft.saving ? l10n.preferencesSaving : '',
            style: type.label.copyWith(color: colors.ink2),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    PreferencesDraft draft,
    PreferenceAttribute attribute,
  ) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final preference = draft.chosen[attribute];
    final importance = draft.importance(attribute);
    final share = importance == Importance.must
        ? draft.impact?.excludedShare[attribute]
        : null;
    return DecoratedBox(
      key: ValueKey(attribute),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaRow(
              title: attributeLabel(attribute, l10n),
              subtitle: preference == null || importance == Importance.none
                  ? l10n.preferencesAnyone
                  : valueText(preference, l10n),
              divider: false,
              onTap: () => unawaited(_edit(draft, attribute)),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MustNiceToggle(
                label: attributeLabel(attribute, l10n),
                value: switch (importance) {
                  Importance.must => PreferenceWeight.must,
                  Importance.nice => PreferenceWeight.nice,
                  Importance.none => PreferenceWeight.any,
                },
                mustLabel: l10n.preferencesMust,
                niceLabel: l10n.preferencesNice,
                anyLabel: l10n.preferencesAny,
                onChanged: (weight) =>
                    _setImportance(draft, attribute, switch (weight) {
                      PreferenceWeight.must => Importance.must,
                      PreferenceWeight.nice => Importance.nice,
                      PreferenceWeight.any => Importance.none,
                    }),
              ),
            ),
            if (share != null)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: Text(
                  share > narrowShare
                      ? l10n.preferencesNarrow((share * 100).round())
                      : l10n.preferencesRulesOut((share * 100).round()),
                  style: type.small.copyWith(
                    color: share > narrowShare ? colors.danger : colors.ink2,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
