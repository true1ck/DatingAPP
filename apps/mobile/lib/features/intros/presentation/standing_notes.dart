/// A selfie asked of the member, said on the Intros tab: why, by when, and what
/// goes on meanwhile.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/standing.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

String _day(DateTime at, AppLocalizations l10n) =>
    DateFormat('EEEE d MMMM', l10n.localeName).format(toIst(at));

/// The line above the week's introductions; null once it has been sent.
String? selfieBanner(NewSelfie? selfie, AppLocalizations l10n) {
  if (selfie == null || selfie.waiting) return null;
  return selfie.held
      ? l10n.introsSelfieBannerHeld
      : l10n.introsSelfieBannerDue(_day(selfie.dueBy, l10n));
}

/// The same in full, where there is nobody to answer.
class SelfieRequest extends StatelessWidget {
  const new(this.selfie, {super.key});

  final NewSelfie selfie;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (selfie.waiting) {
      return MilaHeading(
        title: l10n.introsSelfieWaitingTitle,
        subtitle: selfie.held
            ? l10n.introsSelfieStaffHeld
            : l10n.introsSelfieWaiting,
      );
    }
    final why = switch (selfie.refused) {
      final refused? => l10n.introsSelfieRefused(refused),
      null => switch (selfie.reason) {
        NewSelfieReason.yearly => l10n.introsSelfieYearly,
        NewSelfieReason.photos => l10n.introsSelfiePhotos,
        NewSelfieReason.check ||
        NewSelfieReason.staff => l10n.introsSelfieCheck,
      },
    };
    final meanwhile = selfie.held
        ? l10n.introsSelfieHeld
        : l10n.introsSelfieDue(_day(selfie.dueBy, l10n));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MilaHeading(title: l10n.introsSelfieTitle, subtitle: '$why $meanwhile'),
        const SizedBox(height: 16),
        MilaButton(
          label: l10n.introsSelfieTake,
          onPressed: () => context.go(Paths.newSelfie),
        ),
      ],
    );
  }
}
