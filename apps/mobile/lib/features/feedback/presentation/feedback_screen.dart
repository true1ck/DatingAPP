/// The private answer after a date. Feeling unsafe shows help first, then
/// blocks and reports.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/analytics.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/feedback/presentation/side_view.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Feedback opens this long after the start, and closes this long after it.
const _opensAfter = Duration(hours: 3);
const _closesAfter = Duration(days: 14);
const _commentMax = 500;

final FutureProviderFamily<DateCard, String> _dateProvider = FutureProvider
    .autoDispose
    .family<DateCard, String>(
      (ref, dateId) => ref.watch(datesRepositoryProvider).date(dateId),
    );

class FeedbackScreen extends ConsumerStatefulWidget {
  const new({required this.dateId, super.key});

  final String dateId;

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  final _comment = TextEditingController();
  bool? _showedUp;
  MeetAgain? _meetAgain;
  MatchedProfile? _matched;
  bool? _feltSafe;
  bool _sending = false;
  bool _alreadySent = false;
  AppError? _error;

  /// Set once the answers are in.
  FeedbackResult? _result;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  bool get _complete {
    if (_showedUp == null) return false;
    if (_showedUp == false) return true;
    return _meetAgain != null && _matched != null && _feltSafe != null;
  }

  Future<void> _send(DateCard date) async {
    final showedUp = _showedUp!;
    final comment = _comment.text.trim();
    setState(() {
      _sending = true;
      _error = null;
    });
    final safety = ref.read(safetyRepositoryProvider);
    final result = await Result.guard(
      () => safety.submitFeedback(
        date.dateId,
        DateFeedback(
          otherShowedUp: showedUp,
          meetAgain: showedUp ? _meetAgain : null,
          matchedProfile: showedUp ? _matched : null,
          feltSafe: showedUp ? _feltSafe : null,
          comment: comment.isEmpty ? null : comment,
        ),
      ),
    );
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        ref.read(analyticsProvider).track(AnalyticsEvent.feedbackSubmitted, {
          if (_meetAgain != null) 'meet_again': _meetAgain!.wire,
          'felt_safe': ?_feltSafe,
        });
        if (showedUp && _feltSafe == false) {
          // The server has blocked them already; this drops what this phone
          // still keeps about them.
          final blocked = await Result.guard(() => safety.block(date.other.id));
          if (blocked case Failed(:final error)) {
            logError('forgetting a blocked person', error.code);
          }
          if (!mounted) return;
          ref.read(listsStaleProvider.notifier).mark();
        }
        ref.read(datesRevisionProvider.notifier).bump();
        unawaited(ref.read(badgesProvider.notifier).refresh());
        setState(() {
          _sending = false;
          _result = value;
        });
      case Failed(:final error):
        setState(() {
          _sending = false;
          if (error is RuleError && error.code == 'already_submitted') {
            _alreadySent = true;
          } else {
            _error = error;
          }
        });
    }
  }

  void _close() => context.canPop() ? context.pop() : context.go(Paths.dates);

  /// [more] adds to the safety report that these answers made.
  void _report(DateCard date, {bool more = false}) => unawaited(
    context.push(
      Paths.report(
        context: ContextType.feedback,
        contextId: date.dateId,
        userId: date.other.id,
        more: more,
      ),
      extra: date.other.isBlank ? null : date.other.firstName,
    ),
  );

  Widget _page(Widget body, {Widget? footer}) => MilaScaffold(
    onBack: _close,
    backLabel: AppLocalizations.of(context).feedbackBack,
    body: Padding(padding: const EdgeInsets.only(top: 8), child: body),
    footer: footer,
  );

  /// A state with nothing to fill in.
  Widget _note(
    String title, {
    String? message,
    List<Widget> actions = const [],
  }) => _page(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MilaHeading(title: title, subtitle: message),
        const SizedBox(height: 24),
        ...actions,
      ],
    ),
    footer: MilaButton(
      label: AppLocalizations.of(context).feedbackDone,
      onPressed: _close,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final date = ref.watch(_dateProvider(widget.dateId));
    final card = date.value;
    if (card == null) {
      return _page(
        date.hasError
            ? ErrorBlock(
                message: errorText(date.error!, l10n),
                retryLabel: l10n.coreRetry,
                onRetry: () => ref.invalidate(_dateProvider(widget.dateId)),
              )
            : SkeletonRows(semanticLabel: l10n.feedbackLoading),
      );
    }

    final name = card.other.firstName;
    // Said not to have come: they are asked that, and nothing about the other.
    if (card.missed?.by == MissedBy.me) {
      return SideView(
        date: card,
        onBack: _close,
        onReport: () => _report(card),
        onAnswered: () => ref.invalidate(_dateProvider(widget.dateId)),
      );
    }
    final result = _result;
    if (result != null) return _sent(card, result);
    if (_alreadySent || card.feedbackGiven) {
      return _note(
        l10n.feedbackAlreadyTitle,
        message: l10n.feedbackAlreadyMessage(name),
        actions: [_reportButton(card)],
      );
    }
    if (card.status == DateStatus.cancelled) {
      return _note(l10n.feedbackCancelled);
    }
    final starts = card.slot?.startsAt;
    final now = ref.watch(clockProvider)();
    if (starts == null || now.isBefore(starts.add(_opensAfter))) {
      return _note(
        l10n.feedbackEarlyTitle,
        message: l10n.feedbackEarlyMessage,
        actions: [_reportButton(card)],
      );
    }
    if (now.isAfter(starts.add(_closesAfter))) {
      return _note(
        l10n.feedbackLateTitle,
        message: l10n.feedbackLateMessage(name),
        actions: [_reportButton(card)],
      );
    }
    return _form(context, l10n, card);
  }

  Widget _reportButton(DateCard date) => MilaButton(
    label: AppLocalizations.of(context).feedbackReport(date.other.firstName),
    variant: MilaButtonVariant.outline,
    onPressed: () => _report(date),
  );

  Widget _question(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 6),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.type.bodyStrong.copyWith(color: context.colors.ink),
      ),
    ),
  );

  Widget _form(BuildContext context, AppLocalizations l10n, DateCard date) {
    final name = date.other.firstName;
    final slot = date.slot!;
    final colors = context.colors;
    final type = context.type;
    final online = ref.watch(connectivityProvider);
    final error = _error;
    final unsafe = _showedUp == true && _feltSafe == false;

    return MilaScaffold(
      onBack: _close,
      backLabel: l10n.feedbackBack,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          MilaHeading(
            kicker: l10n.feedbackKicker(
              slot.venue.name,
              formatDay(slot.startsAt),
            ),
            title: l10n.feedbackShowedUp(name),
          ),
          const SizedBox(height: 16),
          BigChoice(
            options: [l10n.feedbackYes, l10n.feedbackNo],
            selected: switch (_showedUp) {
              true => 0,
              false => 1,
              null => null,
            },
            onSelected: _sending
                ? null
                : (index) => setState(() => _showedUp = index == 0),
          ),
          // Said before anything is sent: what the other person will hear.
          if (_showedUp == false) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                l10n.feedbackToldNoShow(name),
                style: type.body.copyWith(color: colors.ink),
              ),
            ),
          ],
          if (_showedUp == true) ...[
            _question(context, l10n.feedbackMeetAgain(name)),
            BigChoice(
              options: [
                l10n.feedbackMeetYes,
                l10n.feedbackMeetUnsure,
                l10n.feedbackNo,
              ],
              selected: _meetAgain?.index,
              onSelected: _sending
                  ? null
                  : (index) =>
                        setState(() => _meetAgain = MeetAgain.values[index]),
            ),
            _question(context, l10n.feedbackMatched(name)),
            TextOptions(
              options: [l10n.feedbackYes, l10n.feedbackMostly, l10n.feedbackNo],
              selected: _matched?.index,
              spacing: 28,
              onSelected: _sending
                  ? null
                  : (index) =>
                        setState(() => _matched = MatchedProfile.values[index]),
            ),
            _question(context, l10n.feedbackSafe),
            TextOptions(
              options: [l10n.feedbackYes, l10n.feedbackNo],
              selected: switch (_feltSafe) {
                true => 0,
                false => 1,
                null => null,
              },
              spacing: 28,
              onSelected: _sending
                  ? null
                  : (index) => setState(() => _feltSafe = index == 0),
            ),
          ],
          if (unsafe) ...[const SizedBox(height: 16), _Unsafe(name: name)],
          if (_showedUp != null) ...[
            const SizedBox(height: 28),
            MilaField(
              controller: _comment,
              label: l10n.feedbackComment,
              helperText: l10n.feedbackCommentHelper(name),
              maxLength: _commentMax,
              counterLabel: l10n.feedbackCommentCounter,
              minLines: 2,
              maxLines: null,
              enabled: !_sending,
              onChanged: (_) => setState(() {}),
            ),
            // Not true of a claim that they didn't come, nor of an answer
            // that blocks them.
            if (_showedUp == true && !unsafe) ...[
              const SizedBox(height: 16),
              Text(
                l10n.feedbackPrivate(name),
                style: type.small.copyWith(color: colors.ink2),
              ),
            ],
          ],
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MilaButton(
              label: l10n.feedbackReport(name),
              variant: MilaButtonVariant.text,
              expand: false,
              onPressed: () => _report(date),
            ),
          ),
        ],
      ),
      // Why it did not go stays beside the button, not at the end of the form.
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  errorText(error, l10n),
                  style: type.body.copyWith(color: colors.danger),
                ),
              ),
            )
          else if (!online)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                l10n.feedbackOffline,
                style: type.body.copyWith(color: colors.ink2),
              ),
            )
          else if (_showedUp == true && !_complete)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                l10n.feedbackAnswerAll,
                style: type.small.copyWith(color: colors.ink2),
              ),
            ),
          MilaButton(
            label: l10n.feedbackSend,
            loading: _sending,
            onPressed:
                _complete &&
                    _comment.text.trim().characters.length <= _commentMax
                ? () => unawaited(_send(date))
                : null,
          ),
        ],
      ),
    );
  }

  Widget _sent(DateCard date, FeedbackResult result) {
    final l10n = AppLocalizations.of(context);
    final name = date.other.firstName;
    if (_showedUp == true && _feltSafe == false) {
      return _note(
        l10n.feedbackThanks,
        message: l10n.feedbackBlockedMessage(name),
        actions: [
          const _CallRow(),
          const SizedBox(height: 16),
          MilaButton(
            label: l10n.feedbackAddMore,
            variant: MilaButtonVariant.outline,
            onPressed: () => _report(date, more: true),
          ),
        ],
      );
    }
    if (result.bothYes) {
      return _note(
        l10n.feedbackBothTitle,
        message: l10n.feedbackBothMessage,
        actions: [
          MilaButton(
            label: l10n.feedbackOpenChat,
            variant: MilaButtonVariant.outline,
            onPressed: () => context.go(Paths.chat(date.dateId)),
          ),
        ],
      );
    }
    return _note(
      l10n.feedbackThanks,
      message: _showedUp == false
          ? l10n.feedbackNoShowMessage(name)
          : _meetAgain == MeetAgain.yes
          ? l10n.feedbackYesMessage(name)
          : l10n.feedbackThanksMessage,
    );
  }
}

/// The emergency number, dialled at once.
class _CallRow extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final number = ref.watch(configProvider).value?.emergencyNumber ?? '112';
    return MilaButton(
      label: l10n.feedbackCall(number),
      icon: MilaIcons.phone,
      variant: MilaButtonVariant.accent,
      onPressed: () => unawaited(ref.read(diallerProvider).call(number)),
    );
  }
}

/// Shown before the answer is sent: help now, and what sending will do.
class _Unsafe extends ConsumerWidget {
  const new({required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final number = ref.watch(configProvider).value?.emergencyNumber ?? '112';
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.soft,
          borderRadius: MilaBorders.sheet,
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.feedbackDanger(number),
                style: context.type.bodyStrong.copyWith(color: colors.ink),
              ),
              const SizedBox(height: 12),
              const _CallRow(),
              const SizedBox(height: 12),
              Text(
                l10n.feedbackWillBlock(name),
                style: context.type.body.copyWith(color: colors.ink2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
