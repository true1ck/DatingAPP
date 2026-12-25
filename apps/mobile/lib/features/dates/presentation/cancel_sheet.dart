/// Cancelling: what happens to the money first, then the button.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/features/dates/application/cancel_controller.dart';
import 'package:mila/features/dates/application/dates_providers.dart';
import 'package:mila/features/dates/presentation/date_parts.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class CancelSheet extends ConsumerStatefulWidget {
  const new(this.dateId, {super.key});

  final String dateId;

  @override
  ConsumerState<CancelSheet> createState() => _CancelSheetState();
}

class _CancelSheetState extends ConsumerState<CancelSheet> {
  final _reason = TextEditingController();

  /// The card as it was confirmed, kept on screen while it is sent.
  DateCard? _sent;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm(DateCard card) async {
    setState(() => _sent = card);
    final done = await ref
        .read(cancelProvider(widget.dateId).notifier)
        .cancel(card, reason: _reason.text);
    if (!mounted) return;
    if (done) {
      context.go(Paths.date(widget.dateId));
    } else {
      setState(() => _sent = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final state = ref.watch(cancelProvider(widget.dateId));
    final online = ref.watch(connectivityProvider);
    final loaded = ref.watch(dateProvider(widget.dateId));
    final card = state.busy ? _sent ?? loaded.value : loaded.value;
    final close = MilaButton(
      label: l10n.datesCancelKeep,
      variant: MilaButtonVariant.text,
      onPressed: () => context.pop(),
    );

    if (card == null) {
      return MilaSheet(
        title: l10n.datesCancelTitle,
        secondaryAction: close,
        child: loaded.hasError
            ? ProblemLine(errorText(loaded.error!, l10n))
            : SkeletonRows(semanticLabel: l10n.datesLoading, count: 2),
      );
    }

    final policy = card.cancelPolicy;
    final price = formatPaise(
      card.payment?.amountPaise ??
          ref.watch(configProvider).value?.datePassPricePaise ??
          0,
    );
    final money = switch (policy.refundIfICancelNow) {
      RefundIfCancel.full => l10n.datesCancelFull(price),
      RefundIfCancel.none => l10n.datesCancelNone(price),
      RefundIfCancel.notApplicable => l10n.datesCancelTell(
        card.other.firstName,
      ),
      RefundIfCancel.unknown => null,
    };
    final problem = state.problem;
    // Said if it can be read; cancelling does not wait for it.
    final cost = ref.watch(cancelWarningProvider(widget.dateId)).value;

    if (!policy.canCancel || money == null) {
      return MilaSheet(
        title: l10n.datesCancelTitle,
        secondaryAction: close,
        child: Text(
          money == null ? l10n.datesCancelUnknown : l10n.datesCancelNot,
          style: type.body.copyWith(color: colors.ink),
        ),
      );
    }

    return MilaSheet(
      title: l10n.datesCancelTitle,
      primaryAction: MilaButton(
        label: l10n.datesCancelConfirm,
        variant: MilaButtonVariant.destructive,
        loading: state.busy,
        onPressed: online ? () => unawaited(_confirm(card)) : null,
      ),
      secondaryAction: close,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (problem != null) ProblemLine(errorText(problem, l10n)),
          if (!online) ProblemLine(l10n.datesNeedConnection),
          Semantics(
            liveRegion: true,
            child: Text(
              money,
              style: type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
          if (policy.refundIfICancelNow != RefundIfCancel.notApplicable)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                l10n.datesCancelTell(card.other.firstName),
                style: type.body.copyWith(color: colors.ink2),
              ),
            ),
          if (cost != null && cost.counts)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  switch ((cost.late, cost.pauses)) {
                    (true, true) => l10n.datesCancelLatePauses,
                    (false, true) => l10n.datesCancelPauses,
                    (true, false) => l10n.datesCancelLate,
                    (false, false) => l10n.datesCancelRule,
                  },
                  style: cost.late || cost.pauses
                      ? type.bodyStrong.copyWith(color: colors.ink)
                      : type.body.copyWith(color: colors.ink2),
                ),
              ),
            ),
          const SizedBox(height: 16),
          MilaField(
            controller: _reason,
            label: l10n.datesCancelReason,
            helperText: l10n.datesCancelReasonHelp,
            maxLength: 300,
            counterLabel: l10n.datesCharacters,
            maxLines: 4,
          ),
        ],
      ),
    );
  }
}
