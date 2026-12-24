/// The routes of the dates tab: the list, a date, and booking by introduction.
/// On a wide or folded-open window the list stays beside what is open.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/application/dates_providers.dart';
import 'package:mila/features/dates/presentation/booking_view.dart';
import 'package:mila/features/dates/presentation/date_parts.dart';
import 'package:mila/features/dates/presentation/date_view.dart';
import 'package:mila/features/dates/presentation/date_words.dart';
import 'package:mila/features/dates/presentation/dates_list.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class DatesScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) =>
      const ListDetail(list: DatesList(), placeholder: _Placeholder());
}

class _Placeholder extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        AppLocalizations.of(context).datesPickOne,
        textAlign: TextAlign.center,
        style: context.type.body.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}

/// Back to the list, unless it is already beside. Ask with the screen's own
/// context: inside a pane the window is only that pane.
VoidCallback? _back(BuildContext context) => MilaWindow.of(context).twoPane
    ? null
    : () => context.canPop() ? context.pop() : context.go(Paths.dates);

/// `/dates/:dateId`.
class DateScreen extends ConsumerWidget {
  const new(this.dateId, {super.key});

  final String dateId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onBack = _back(context);
    return ListDetail(
      list: DatesList(selected: dateId),
      placeholder: const _Placeholder(),
      detail: Builder(
        builder: (context) {
          final date = ref.watch(dateProvider(dateId));
          final card = date.value;
          if (card == null) {
            if (date.hasError) {
              return DateMissing(
                error: date.error,
                onRetry: () => ref.invalidate(dateProvider(dateId)),
                onBack: onBack,
              );
            }
            return _Loading(onBack: onBack);
          }
          return isChoosing(card) || isLapsed(card)
              ? BookingView(card: card, onBack: onBack)
              : DateView(card: card, onBack: onBack);
        },
      ),
    );
  }
}

/// `/dates/book/:introId`: finds the date of a mutual yes.
class BookScreen extends ConsumerWidget {
  const new(this.introId, {super.key});

  final String introId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dates = ref.watch(datesProvider);
    final list = dates.value;
    final found = list == null
        ? null
        : [
            ...list.upcoming,
            ...list.past,
          ].where((date) => date.introId == introId).firstOrNull;
    final onBack = _back(context);
    return ListDetail(
      list: DatesList(selected: found?.dateId),
      placeholder: const _Placeholder(),
      detail: Builder(
        builder: (context) {
          if (found == null) {
            if (list != null || dates.hasError) {
              return DateMissing(
                error: list != null ? null : dates.error,
                onRetry: () => ref.invalidate(datesProvider),
                onBack: onBack,
              );
            }
            return _Loading(onBack: onBack);
          }
          final card = ref.watch(dateProvider(found.dateId)).value ?? found;
          // An introduction stays mutual after its date: what is met or
          // cancelled is shown as it is, not as something to book.
          return card.isOver && !isLapsed(card) ||
                  card.step == DateStep.feedbackDue
              ? DateView(card: card, onBack: onBack)
              : BookingView(card: card, onBack: onBack);
        },
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const new({required this.onBack});

  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MilaScaffold(
      onBack: onBack,
      backLabel: l10n.datesBack,
      body: SkeletonRows(semanticLabel: l10n.datesLoading),
    );
  }
}
