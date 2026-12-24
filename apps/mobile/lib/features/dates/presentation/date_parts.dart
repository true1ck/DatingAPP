/// Pieces the date screens share.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/presentation/date_words.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The other person's picture, or their initial.
class PersonThumb extends ConsumerWidget {
  const new(this.person, {this.size = 48, this.muted = false, super.key});

  final Person person;
  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = person.photo;
    final path = photo == null || photo.locked ? null : photo.path;
    final image = path == null
        ? null
        : ref.watch(photoProvider((path: path, small: true))).value;
    final name = person.firstName;
    return MilaThumb(
      image: image,
      size: size,
      muted: muted,
      initial: name.isEmpty ? null : name.characters.first,
      semanticLabel: name,
    );
  }
}

/// A time and place, written large, with the café's picture above.
class SlotSummary extends StatelessWidget {
  const new(this.slot, {this.picture = true, this.travel = true, super.key});

  final Slot slot;
  final bool picture;
  final bool travel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final venue = slot.venue;
    final minutes = slot.myTravelMinutes;
    final window = MilaWindow.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (picture && !window.short) ...[
          PlacePhoto(
            name: venue.name,
            image: venueImage(venue),
            height: window.small ? 120 : 176,
            retryLabel: l10n.coreRetry,
          ),
          const SizedBox(height: 14),
        ],
        Text(
          dayTime(slot.startsAt, l10n),
          style: type.title.copyWith(color: colors.ink),
        ),
        const SizedBox(height: 4),
        Text(venueLine(venue), style: type.body.copyWith(color: colors.ink)),
        if (venue.address.isNotEmpty)
          Text(venue.address, style: type.small.copyWith(color: colors.ink2)),
        if (travel && minutes != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.datesTravelMine(minutes),
              style: type.small.copyWith(color: colors.ink2),
            ),
          ),
        if (venue.firstDateMenu case final menu? when menu.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              l10n.datesMenu(menu),
              style: type.small.copyWith(color: colors.ink2),
            ),
          ),
      ],
    );
  }
}

/// Why something was refused, read out when it appears.
class ProblemLine extends StatelessWidget {
  const new(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: context.type.bodyStrong.copyWith(color: context.colors.danger),
      ),
    ),
  );
}

/// A date that could not be read: either it is not there, or the read failed.
class DateMissing extends StatelessWidget {
  const new({
    required this.error,
    required this.onRetry,
    required this.onBack,
    super.key,
  });

  final Object? error;
  final VoidCallback onRetry;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gone =
        error == null ||
        (error is RuleError && (error! as RuleError).code == 'not_found');
    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.datesBack,
      body: gone
          // An old notification can point at a date that is gone: go on.
          ? EmptyBlock(
              title: l10n.datesNotFound,
              actionLabel: l10n.datesNotFoundAction,
              onAction: () => context.go(Paths.dates),
            )
          : ErrorBlock(
              message: errorText(error!, l10n),
              retryLabel: l10n.coreRetry,
              onRetry: onRetry,
            ),
    );
  }
}
