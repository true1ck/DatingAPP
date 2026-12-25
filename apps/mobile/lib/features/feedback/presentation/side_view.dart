/// For a member said not to have come: what was said, whether they were there,
/// and what follows. Nothing is asked of them about the other person.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _noteMax = 500;

class SideView extends ConsumerStatefulWidget {
  const new({
    required this.date,
    required this.onBack,
    required this.onReport,
    required this.onAnswered,
    super.key,
  });

  /// Its `missed` is said of this member.
  final DateCard date;
  final VoidCallback onBack;
  final VoidCallback onReport;

  /// The answer is in: what the date says has changed.
  final VoidCallback onAnswered;

  @override
  ConsumerState<SideView> createState() => _SideViewState();
}

class _SideViewState extends ConsumerState<SideView> {
  final _note = TextEditingController();
  bool? _wasThere;
  bool _sending = false;
  AppError? _error;

  /// The date as the server left it once the answer was taken.
  DateCard? _sent;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final note = _note.text.trim();
    setState(() {
      _sending = true;
      _error = null;
    });
    final result = await Result.guard(
      () => ref
          .read(safetyRepositoryProvider)
          .answerNoShow(
            widget.date.dateId,
            wasThere: _wasThere!,
            note: note.isEmpty ? null : note,
          ),
    );
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        ref.read(datesRevisionProvider.notifier).bump();
        unawaited(ref.read(badgesProvider.notifier).refresh());
        setState(() {
          _sending = false;
          _sent = value;
        });
        widget.onAnswered();
      case Failed(:final error):
        setState(() {
          _sending = false;
          _error = error;
        });
        // Answered already, or decided meanwhile: read how it stands.
        if (error is RuleError) widget.onAnswered();
    }
  }

  String _until(DateTime instant) => DateFormat(
    'EEEE d MMMM',
    AppLocalizations.of(context).localeName,
  ).format(toIst(instant));

  /// A state with nothing left to answer.
  Widget _state(String title, List<String> lines) {
    final l10n = AppLocalizations.of(context);
    return MilaScaffold(
      onBack: widget.onBack,
      backLabel: l10n.feedbackBack,
      body: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MilaHeading(title: title, subtitle: lines.join(' ')),
            const SizedBox(height: 24),
            MilaButton(
              label: l10n.feedbackReport(widget.date.other.firstName),
              variant: MilaButtonVariant.outline,
              onPressed: widget.onReport,
            ),
          ],
        ),
      ),
      footer: MilaButton(label: l10n.feedbackDone, onPressed: widget.onBack),
    );
  }

  String _checking(AppLocalizations l10n, Missed missed) =>
      switch (missed.pausedUntil) {
        final until? => l10n.feedbackSideStillPaused(_until(until)),
        null => l10n.feedbackSideMessage,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sent = _sent?.missed;
    if (sent != null) {
      if (_wasThere ?? false) {
        return _state(l10n.feedbackSideTitle, [_checking(l10n, sent)]);
      }
      return _state(l10n.feedbackSideThanks, [
        switch (sent.pausedUntil) {
          final until? => l10n.feedbackSidePaused(_until(until)),
          null => l10n.feedbackSideRecorded,
        },
      ]);
    }

    final date = widget.date;
    final missed = date.missed!;
    final paused = switch (missed.pausedUntil) {
      final until? => l10n.feedbackSidePaused(_until(until)),
      null => null,
    };
    if (!missed.answered && missed.canContest) {
      return _form(context, l10n, missed);
    }
    if (missed.state == MissedState.checking) {
      // Unanswered and past the time to answer: nothing is marked yet.
      return missed.answered
          ? _state(l10n.feedbackSideTitle, [_checking(l10n, missed)])
          : _state(l10n.datesMissedCheckingUnanswered, [?paused]);
    }
    // Decided, or too late to say.
    return _state(l10n.feedbackSideMarked, [?paused, l10n.feedbackSideClosed]);
  }

  Widget _form(BuildContext context, AppLocalizations l10n, Missed missed) {
    final date = widget.date;
    final name = date.other.firstName;
    final slot = date.slot;
    final colors = context.colors;
    final type = context.type;
    final online = ref.watch(connectivityProvider);
    final error = _error;
    final wasThere = _wasThere;
    // Where things stand before they answer.
    final standing = switch (missed.state) {
      MissedState.asked when missed.checkedIn => l10n.feedbackSideCheckedIn,
      MissedState.asked => switch (missed.answerBy) {
        final by? => l10n.feedbackSideIfSilent(
          '${formatDay(by)}, ${formatTime(by)}',
        ),
        null => null,
      },
      MissedState.confirmed => [
        switch (missed.pausedUntil) {
          final until? => l10n.feedbackSidePaused(_until(until)),
          null => l10n.feedbackSideMarked,
        },
        l10n.feedbackSideContest,
      ].join(' '),
      _ => l10n.feedbackSideLooking,
    };

    Widget words(String text, {bool live = false}) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Semantics(
        liveRegion: live,
        child: Text(text, style: type.body.copyWith(color: colors.ink)),
      ),
    );

    return MilaScaffold(
      onBack: widget.onBack,
      backLabel: l10n.feedbackBack,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              l10n.feedbackSideSaid(name),
              style: type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
          const SizedBox(height: 16),
          MilaHeading(
            kicker: slot == null
                ? null
                : l10n.feedbackKicker(
                    slot.venue.name,
                    formatDay(slot.startsAt),
                  ),
            title: l10n.feedbackSideQuestion,
          ),
          if (standing != null) words(standing),
          const SizedBox(height: 16),
          BigChoice(
            options: [l10n.feedbackSideYes, l10n.feedbackSideNo],
            selected: switch (wasThere) {
              true => 0,
              false => 1,
              null => null,
            },
            onSelected: _sending
                ? null
                : (index) => setState(() => _wasThere = index == 0),
          ),
          // Said before it is sent: what the other person will hear. A date
          // already marked stays as it is when they agree.
          if (wasThere == true)
            words(l10n.feedbackSideThenYes(name), live: true)
          else if (wasThere == false && missed.state != MissedState.confirmed)
            words(l10n.feedbackSideThenNo(name), live: true),
          if (wasThere != null) ...[
            const SizedBox(height: 24),
            MilaField(
              controller: _note,
              label: l10n.feedbackSideNote,
              helperText: l10n.feedbackCommentHelper(name),
              maxLength: _noteMax,
              counterLabel: l10n.feedbackCommentCounter,
              minLines: 2,
              maxLines: null,
              enabled: !_sending,
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MilaButton(
              label: l10n.feedbackReport(name),
              variant: MilaButtonVariant.text,
              expand: false,
              onPressed: widget.onReport,
            ),
          ),
        ],
      ),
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
            ),
          MilaButton(
            label: l10n.feedbackSend,
            loading: _sending,
            onPressed:
                wasThere != null &&
                    _note.text.trim().characters.length <= _noteMax
                ? () => unawaited(_send())
                : null,
          ),
        ],
      ),
    );
  }
}
