/// The weekly moment: who was chosen, before the introductions themselves.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Theme;
import 'package:mila/core/formats.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/intros/application/week.dart';
import 'package:mila/features/intros/presentation/words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class RevealView extends ConsumerWidget {
  const new({required this.reveal, required this.intros, super.key});

  final Reveal reveal;

  /// The introductions of this drop, not empty.
  final List<Intro> intros;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // A later send of the week has its own time.
    final at = reveal.at ?? ref.watch(weekProvider).value?.lastDrop?.at;
    final answerBy = intros
        .map((intro) => intro.expiresAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final people = [
      for (final intro in intros)
        RevealPerson(
          name: intro.other.firstName,
          image: pictureOf(ref, intro.other.photo),
          semanticLabel: l10n.introsPhotoOf(intro.other.firstName),
        ),
    ];

    return Theme(
      data: photoTheme(),
      child: Builder(
        builder: (context) {
          final colors = context.colors;
          final type = context.type;
          return MilaScaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 24),
                MilaHeading(
                  kicker: at == null
                      ? null
                      : '${formatDay(at)} · ${formatTime(at)}',
                  title: l10n.introsRevealTitle(reveal.introIds.length),
                  large: true,
                ),
                const SizedBox(height: 24),
                RevealSpread(intros: people),
                const SizedBox(height: 20),
                Text(
                  '${l10n.introsRevealSubtitle} '
                  '${l10n.introsAnswerBy(dayAndTime(answerBy, l10n))}.',
                  style: type.body.copyWith(color: colors.ink2),
                ),
              ],
            ),
            footer: MilaButton(
              label: intros.length == 1
                  ? l10n.introsMeetOne(intros.first.other.firstName)
                  : l10n.introsMeetThem,
              variant: MilaButtonVariant.white,
              onPressed: () =>
                  unawaited(ref.read(weekProvider.notifier).seen(reveal)),
            ),
          );
        },
      ),
    );
  }
}
