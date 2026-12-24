/// One person in full, with the answer to give at the foot.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/profile_data.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class IntroProfileScreen extends ConsumerStatefulWidget {
  const new({required this.introId, super.key});

  final String introId;

  @override
  ConsumerState<IntroProfileScreen> createState() => _IntroProfileScreenState();
}

class _IntroProfileScreenState extends ConsumerState<IntroProfileScreen> {
  final _scroll = ScrollController();
  late final Analytics _analytics;

  /// Kept while the profile is read again after the introduction moves on.
  PublicProfile? _last;

  /// How far down the profile was read, from 0 to 1.
  double _depth = 0;

  @override
  void initState() {
    super.initState();
    _analytics = ref.read(analyticsProvider);
    _scroll.addListener(_measure);
  }

  @override
  void dispose() {
    if (_last != null) {
      _analytics.track(AnalyticsEvent.profileViewed, {
        'intro_id': widget.introId,
        'scroll_depth': (_depth * 100).round(),
      });
    }
    _scroll.dispose();
    super.dispose();
  }

  void _measure() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.maxScrollExtent <= 0) return;
    _depth = math.max(
      _depth,
      (position.pixels / position.maxScrollExtent).clamp(0, 1),
    );
  }

  void _back() => context.canPop() ? context.pop() : context.go(Paths.intros);

  /// The page while there is no profile to show.
  Widget _frame(AppLocalizations l10n, Widget child) => MilaScaffold(
    onBack: _back,
    backLabel: l10n.introsBack,
    body: Padding(padding: const EdgeInsets.only(top: 24), child: child),
  );

  Widget _gone(AppLocalizations l10n) => _frame(
    l10n,
    EmptyBlock(
      title: l10n.introsNotAvailableTitle,
      actionLabel: l10n.introsBackToIntros,
      onAction: () => context.go(Paths.intros),
    ),
  );

  Widget _failed(AppLocalizations l10n, Object error, VoidCallback retry) =>
      _frame(
        l10n,
        ErrorBlock(
          message: errorText(error, l10n),
          retryLabel: l10n.coreRetry,
          onRetry: retry,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final week = ref.watch(weekProvider);
    final data = week.value;
    final loading = _frame(
      l10n,
      SkeletonRows(semanticLabel: l10n.introsProfileLoading),
    );
    if (data == null) {
      final error = week.error;
      return error == null
          ? loading
          : _failed(l10n, error, () => ref.invalidate(weekProvider));
    }
    final intro = data.byId(widget.introId);
    if (intro == null) return _gone(l10n);

    final person = ref.watch(personProvider(intro.profileKey));
    final error = person.error;
    if (error is RuleError && error.code == 'not_visible') return _gone(l10n);
    final profile = person.value ?? _last;
    if (profile == null) {
      return error == null
          ? loading
          : _failed(
              l10n,
              error,
              () => ref.invalidate(personProvider(intro.profileKey)),
            );
    }
    _last = profile;

    final name = profile.person.firstName;
    final open = intro.status == IntroStatus.open && !data.suspended;
    void report() => context.push(
      Paths.report(
        context: ContextType.intro,
        contextId: intro.introId,
        userId: intro.other.id,
      ),
      extra: name,
    );

    return ProfileView(
      controller: _scroll,
      data: profileViewData(
        profile,
        l10n: l10n,
        image: (picture) => pictureOf(ref, picture),
        lockedMessage: l10n.introsPhotoLocked(name),
        why: intro.note,
        notice: _theirYes(l10n, intro),
      ),
      whyLabel: l10n.introsWhyYouTwo,
      yesLabel: l10n.introsYesToThis,
      onYes: open
          ? (item) => context.push(
              Uri(
                path: Paths.introYes(intro.introId),
                queryParameters: {
                  'type': item is ProfileViewPrompt
                      ? YesTargetType.prompt.wire
                      : YesTargetType.photo.wire,
                  'target': item.id,
                },
              ).toString(),
            )
          : null,
      footer: _footer(l10n, intro, name, open, _dateOf(intro)),
      onBack: _back,
      backLabel: l10n.introsBack,
      onMore: report,
      moreLabel: l10n.introsMore,
      onReport: report,
      reportLabel: l10n.introsReport(name),
    );
  }

  /// The date of a mutual one, once read.
  DateCard? _dateOf(Intro intro) {
    if (intro.status != IntroStatus.mutual) return null;
    final dates = ref.watch(introDatesProvider).value;
    return dates?[intro.introId];
  }

  String? _theirYes(AppLocalizations l10n, Intro intro) {
    final hint = intro.theirYesHint;
    if (hint == null) return null;
    final name = intro.other.firstName;
    final question = hint.promptQuestion;
    final note = hint.note;
    return [
      if (hint.targetType == YesTargetType.prompt && question != null)
        l10n.introsTheyLikedPrompt(name, question)
      else if (hint.targetType == YesTargetType.photo)
        l10n.introsTheyLikedPhoto(name)
      else
        l10n.introsTheyLikedProfile(name),
      if (note != null && note.isNotEmpty) l10n.introsTheirNote(note),
    ].join('\n');
  }

  Widget? _footer(
    AppLocalizations l10n,
    Intro intro,
    String name,
    bool open,
    DateCard? date,
  ) {
    if (open) {
      return ProfileActionBar(
        passLabel: l10n.introsPass,
        yesLabel: switch (buttonName(name)) {
          final short? => l10n.introsYesTo(short),
          null => l10n.introsSayYes,
        },
        onPass: () => context.push(Paths.introPass(intro.introId)),
        onYes: () => context.push(Paths.introYes(intro.introId)),
      );
    }
    return switch (intro.status) {
      IntroStatus.waiting => _Standing(text: l10n.introsStatusWaiting),
      IntroStatus.mutual => _Standing(
        text: matchLine(date, l10n),
        action: MilaButton(
          label: matchAction(date, l10n),
          onPressed: () => context.go(matchPath(intro.introId, date)),
        ),
      ),
      IntroStatus.closed => _Standing(
        text: intro.myResponse?.kind == ResponseKind.pass
            ? l10n.introsStatusPassed
            : l10n.introsStatusClosed,
      ),
      IntroStatus.expired => _Standing(text: l10n.introsStatusExpired),
      IntroStatus.open || IntroStatus.unknown => null,
    };
  }
}

/// Where the introduction stands, in place of the two buttons.
class _Standing extends StatelessWidget {
  const new({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.paper,
        border: Border(top: BorderSide(color: colors.hairline)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: MilaSizes.content),
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 14, side, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      text,
                      style: context.type.body.copyWith(color: colors.ink),
                    ),
                  ),
                  if (action case final button?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: button,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
