/// This week's introductions, one to a screen.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show RefreshIndicator;
import 'package:mila/app/links.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/pass_sheet.dart';
import 'package:mila/features/intros/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class StoriesView extends ConsumerStatefulWidget {
  const new({
    required this.intros,
    this.dates = const {},
    this.lapsed = const [],
    super.key,
  });

  final List<Intro> intros;

  /// Ones that ran out unanswered, said so that they don't just vanish.
  final List<Intro> lapsed;

  /// The dates of the mutual ones, by introduction.
  final Map<String, DateCard> dates;

  @override
  ConsumerState<StoriesView> createState() => _StoriesViewState();
}

class _StoriesViewState extends ConsumerState<StoriesView> {
  /// The introduction on screen, kept by id when the list changes.
  String? _shown;

  int get _index {
    final at = widget.intros.indexWhere((intro) => intro.introId == _shown);
    return at < 0 ? 0 : at;
  }

  IntroCard _card(AppLocalizations l10n, Intro intro, int index) {
    final name = intro.other.firstName;
    final count = widget.intros.length;
    final date = widget.dates[intro.introId];
    return IntroCard(
      name: name,
      age: intro.other.age,
      image: pictureOf(ref, intro.other.photo),
      imageLabel: l10n.introsPhotoOf(name),
      verifiedLabel: intro.other.verified ? l10n.coreVerified : null,
      details: intro.other.area,
      why: intro.note,
      counter: count > 1 ? l10n.introsCounter(index + 1, count) : null,
      deadline: intro.status == IntroStatus.open
          ? l10n.introsAnswerBy(dayAndTime(intro.expiresAt, l10n))
          : switch (widget.lapsed) {
              [] => null,
              [final one] => l10n.introsLapsedOne(one.other.firstName),
              final several => l10n.introsLapsedSeveral(several.length),
            },
      status: switch (intro.status) {
        IntroStatus.waiting => l10n.introsStatusWaiting,
        IntroStatus.mutual => matchLine(date, l10n),
        _ => null,
      },
      canPass: intro.status == IntroStatus.open,
      profileLabel: intro.status == IntroStatus.mutual
          ? matchAction(date, l10n)
          : switch (buttonName(name)) {
              final short? => l10n.introsSeeProfile(short),
              null => l10n.introsSeeTheirProfile,
            },
      retryLabel: l10n.coreRetry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final intros = widget.intros;
    final story = IntroStory(
      intros: [
        for (final (index, intro) in intros.indexed) _card(l10n, intro, index),
      ],
      index: _index,
      onIndexChanged: (index) => _shown = intros[index].introId,
      passLabel: l10n.introsPass,
      onPass: (index) => unawaited(
        showMilaSheet<void>(
          context,
          closeLabel: l10n.coreClose,
          builder: (context) => PassSheet(introId: intros[index].introId),
        ),
      ),
      moreLabel: l10n.introsMore,
      onMore: (index) {
        final intro = intros[index];
        unawaited(
          context.push(
            Paths.report(
              context: ContextType.intro,
              contextId: intro.introId,
              userId: intro.other.id,
            ),
            extra: intro.other.firstName,
          ),
        );
      },
      onSeeProfile: (index) {
        final intro = intros[index];
        context.go(
          intro.status == IntroStatus.mutual
              ? matchPath(intro.introId, widget.dates[intro.introId])
              : Paths.intro(intro.introId),
        );
      },
    );
    // Pulling down reads the week again; the story itself only pages sideways.
    return LayoutBuilder(
      builder: (context, constraints) => RefreshIndicator(
        onRefresh: () => ref.read(weekProvider.notifier).refresh(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            child: story,
          ),
        ),
      ),
    );
  }
}
