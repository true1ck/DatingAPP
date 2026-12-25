/// The day of the date: where and when, sharing it, checking in, and help.
///
/// Help never waits for the network: the call starts at once, and the alert to
/// Mila is sent until it arrives. It is on the screen whatever else fails.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show SelectableText, Theme;
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/date_day/application/check_in.dart';
import 'package:mila/features/date_day/application/date_day.dart';
import 'package:mila/features/date_day/presentation/help_panel.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Check-in is open from the start of the date to twelve hours after it.
const _closesAfter = Duration(hours: 12);
const _dueAfter = Duration(minutes: 45);

/// Whether Mila can be told that help is wanted: at any time once there is a
/// time and a place, and for half a day after a date that was called off. With
/// nothing read yet it is tried.
bool _canTell(DateCard? date, DateTime now) {
  if (date == null) return true;
  final starts = date.slot?.startsAt;
  return starts != null &&
      (date.status != DateStatus.cancelled ||
          !now.isAfter(starts.add(_closesAfter)));
}

class DateDayScreen extends ConsumerStatefulWidget {
  const new({required this.dateId, super.key});

  final String dateId;

  @override
  ConsumerState<DateDayScreen> createState() => _DateDayScreenState();
}

class _DateDayScreenState extends ConsumerState<DateDayScreen> {
  final _scroll = ScrollController();
  late final Timer _clock;
  late final AppLifecycleListener _lifecycle;
  PushPermission? _permission;
  bool _askedForHelp = false;
  bool _cannotCall = false;
  bool _sharing = false;
  String? _shareNote;
  AppError? _shareError;

  @override
  void initState() {
    super.initState();
    // The buttons open and close with the time of day.
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(_readPermission());
        unawaited(_reload());
      },
    );
    unawaited(_readPermission());
    // A provider may not change while the tree is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(checkinProvider.notifier).restore(widget.dateId));
      // Puts the check-in reminder on this phone, from the saved list if there
      // is no connection.
      unawaited(ref.read(badgesProvider.notifier).refresh());
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    _lifecycle.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _readPermission() async {
    final permission = await ref.read(pushProvider).permission();
    if (mounted) setState(() => _permission = permission);
  }

  Future<void> _allowReminders() async {
    final permission = await ref.read(deviceRegistrarProvider).enable();
    await ref.read(badgesProvider.notifier).refresh();
    if (mounted) setState(() => _permission = permission);
  }

  Future<void> _reload() async {
    ref
      ..invalidate(dateDayProvider(widget.dateId))
      ..invalidate(sharedUntilProvider(widget.dateId));
    try {
      await ref.read(dateDayProvider(widget.dateId).future);
    } on AppError {
      // The screen says so from the provider's state.
    }
  }

  /// Someone asked to agree again has no tabs behind this screen.
  bool get _askedAgain {
    final session = ref.read(sessionProvider);
    return session is SignedIn && session.onboarding.mustAgreeAgain;
  }

  void _back() => context.canPop()
      ? context.pop()
      : context.go(_askedAgain ? Paths.safety : Paths.dates);

  String get _number =>
      ref.read(configProvider).value?.emergencyNumber ?? '112';

  Future<void> _call(String number) async {
    final placed = await ref.read(diallerProvider).call(number);
    if (!placed && mounted) setState(() => _cannotCall = true);
  }

  void _help({required bool tell}) {
    // The call first, then the alert: neither waits for the other.
    unawaited(_call(_number));
    if (tell) {
      unawaited(
        ref
            .read(checkinProvider.notifier)
            .answer(widget.dateId, CheckinAnswer.needHelp),
      );
    }
    ref.read(hapticsProvider).warning();
    setState(() => _askedForHelp = true);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _answer(CheckinAnswer answer) {
    unawaited(ref.read(checkinProvider.notifier).answer(widget.dateId, answer));
    ref.read(hapticsProvider).success();
    // "I'm okay" takes the help panel away; the team still sees what was asked.
    if (answer == CheckinAnswer.allGood) setState(() => _askedForHelp = false);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _share() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _sharing = true;
      _shareError = null;
      _shareNote = null;
    });
    final result = await Result.guard(
      () => ref.read(safetyRepositoryProvider).createShareLink(widget.dateId),
    );
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        ref.invalidate(sharedUntilProvider(widget.dateId));
        final outcome = await ref
            .read(sharerProvider)
            .text(l10n.dateDayShareMessage(value.url));
        if (!mounted) return;
        setState(() {
          _sharing = false;
          if (outcome == ShareOutcome.copied) {
            _shareNote = l10n.dateDayShareCopied;
          } else if (outcome == ShareOutcome.failed) {
            _shareNote = l10n.dateDayShareNotCopied(value.url);
          }
        });
      case Failed(:final error):
        setState(() {
          _sharing = false;
          _shareError = error;
        });
    }
  }

  Future<void> _stopSharing() async {
    setState(() {
      _sharing = true;
      _shareError = null;
      _shareNote = null;
    });
    final result = await Result.guard(
      () => ref.read(safetyRepositoryProvider).revokeShareLink(widget.dateId),
    );
    if (!mounted) return;
    if (result is Ok) ref.invalidate(sharedUntilProvider(widget.dateId));
    setState(() {
      _sharing = false;
      if (result case Failed(:final error)) _shareError = error;
    });
  }

  void _report(DateCard date) => unawaited(
    context.push(
      Paths.report(
        context: ContextType.date,
        contextId: date.dateId,
        userId: date.other.id,
      ),
      extra: date.other.isBlank ? null : date.other.firstName,
    ),
  );

  @override
  Widget build(BuildContext context) => Theme(
    data: photoTheme(),
    child: Builder(builder: _screen),
  );

  Widget _screen(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final date = ref.watch(dateDayProvider(widget.dateId));
    final checkin =
        ref.watch(checkinProvider.select((all) => all[widget.dateId])) ??
        const CheckinState();
    final config = ref.watch(configProvider).value;
    final number = config?.emergencyNumber ?? '112';
    final now = ref.watch(clockProvider)();
    final card = date.value;
    final answer = checkin.sent?.checkin.answer ?? card?.checkin?.answer;
    final helpOn =
        _askedForHelp ||
        checkin.helpWaiting ||
        answer == CheckinAnswer.needHelp;

    return MilaScaffold(
      onBack: _back,
      backLabel: l10n.dateDayBack,
      controller: _scroll,
      notice: card != null && date.hasError ? l10n.dateDayStale : null,
      onRefresh: _reload,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          if (helpOn)
            HelpPanel(
              number: number,
              safetyPhone: config?.safetyPhone,
              checkin: checkin,
              told: _canTell(card, now),
              cannotCall: _cannotCall,
              onCall: (to) => unawaited(_call(to)),
            ),
          if (card != null)
            ..._details(context, l10n, card, checkin, now)
          else if (date.hasError)
            ErrorBlock(
              message: errorText(date.error!, l10n),
              retryLabel: l10n.coreRetry,
              onRetry: () => unawaited(_reload()),
            )
          else
            SkeletonRows(semanticLabel: l10n.dateDayLoading),
        ],
      ),
      footer: _actions(
        context,
        l10n,
        card,
        now,
        number,
        // Help asked for by mistake can be taken back at any time.
        helped: helpOn && _canTell(card, now),
      ),
    );
  }

  List<Widget> _details(
    BuildContext context,
    AppLocalizations l10n,
    DateCard date,
    CheckinState checkin,
    DateTime now,
  ) {
    final colors = context.colors;
    final type = context.type;
    final slot = date.slot;
    final name = date.other.firstName;
    final cancelled = date.status == DateStatus.cancelled;

    if (cancelled || slot == null) {
      return [
        MilaHeading(
          title: cancelled ? l10n.dateDayCancelled : l10n.dateDayNoTime,
          subtitle: date.other.isBlank ? null : l10n.dateDayWithName(name),
        ),
        const SizedBox(height: 16),
        MilaRowGroup(
          children: [
            MilaRow(
              title: date.other.isBlank
                  ? l10n.dateDayReportPerson
                  : l10n.dateDayReport(name),
              onTap: () => _report(date),
            ),
          ],
        ),
      ];
    }

    final starts = slot.startsAt;
    final venue = slot.venue;
    final today =
        toIst(starts).difference(toIst(now)).inHours.abs() < 24 &&
        toIst(starts).day == toIst(now).day;
    final answer = checkin.sent?.checkin.answer ?? date.checkin?.answer;
    final left =
        checkin.waiting.contains(CheckinAnswer.left) ||
        answer == CheckinAnswer.left;
    final over = date.step == DateStep.feedbackDue && !date.feedbackGiven;
    final shareable =
        date.status == DateStatus.booked &&
        !now.isAfter(starts.add(_closesAfter));

    return [
      MilaHeading(
        kicker: today ? l10n.dateDayTitle : formatDay(starts),
        title: l10n.dateDayHeadline(formatTime(starts), venue.name),
        subtitle: date.other.isBlank
            ? (venue.address.isEmpty ? null : venue.address)
            : venue.address.isEmpty
            ? l10n.dateDayWithName(name)
            : l10n.dateDayWith(name, venue.address),
        large: true,
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: MilaButton(
          label: l10n.dateDayDirections,
          icon: MilaIcons.mapPin,
          variant: MilaButtonVariant.text,
          expand: false,
          onPressed: () => unawaited(
            ref
                .read(mapsProvider)
                .open(
                  query: '${venue.name}, ${venue.address}',
                  lat: venue.lat,
                  lng: venue.lng,
                ),
          ),
        ),
      ),
      if (left) ...[
        const SizedBox(height: 16),
        MilaHeading(
          title: l10n.dateDayLeftTitle,
          subtitle: date.other.isBlank
              ? l10n.dateDayLeftHintPlain
              : l10n.dateDayLeftHint(name),
        ),
        const SizedBox(height: 12),
        MilaButton(
          label: date.other.isBlank
              ? l10n.dateDayReportPerson
              : l10n.dateDayReport(name),
          variant: MilaButtonVariant.outlineOnDark,
          onPressed: () => _report(date),
        ),
      ],
      const SizedBox(height: 16),
      MilaRowGroup(
        children: [
          if (shareable) _shareRow(context, l10n, starts, now),
          _checkinRow(l10n, date, checkin, now),
        ],
      ),
      if (checkin.refusal case final refusal?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            liveRegion: true,
            child: Text(
              errorText(refusal, l10n),
              style: type.body.copyWith(color: colors.danger),
            ),
          ),
        ),
      if (over) ...[
        const SizedBox(height: 16),
        MilaButton(
          label: l10n.dateDayFeedback,
          variant: MilaButtonVariant.outlineOnDark,
          onPressed: () =>
              unawaited(context.push(Paths.feedback(widget.dateId))),
        ),
      ],
      const SizedBox(height: 16),
      MilaRowGroup(
        children: [
          MilaRow(
            title: l10n.dateDaySafetyTips,
            onTap: () => unawaited(
              context.push(_askedAgain ? Paths.safety : Paths.help),
            ),
          ),
          MilaRow(
            title: date.other.isBlank
                ? l10n.dateDayReportPerson
                : l10n.dateDayReport(name),
            onTap: () => _report(date),
          ),
        ],
      ),
    ];
  }

  Widget _shareRow(
    BuildContext context,
    AppLocalizations l10n,
    DateTime starts,
    DateTime now,
  ) {
    final colors = context.colors;
    final type = context.type;
    final until = ref.watch(sharedUntilProvider(widget.dateId)).value;
    final on = until != null && until.isAfter(now);
    final online = ref.watch(connectivityProvider);
    final error = _shareError;
    final note = !online ? l10n.dateDayShareOffline : _shareNote;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MilaRow(
          title: on ? l10n.dateDayShareOnTitle : l10n.dateDayShareTitle,
          subtitle: on
              ? l10n.dateDayShareOnHint(formatTime(until), formatDay(until))
              : l10n.dateDayShareHint,
          divider: false,
          trailing: on
              ? null
              : MilaButton(
                  label: l10n.dateDayShare,
                  variant: MilaButtonVariant.outlineOnDark,
                  expand: false,
                  height: 48,
                  loading: _sharing,
                  onPressed: online ? () => unawaited(_share()) : null,
                ),
        ),
        if (on)
          Wrap(
            spacing: 24,
            children: [
              MilaButton(
                label: l10n.dateDayShareAgain,
                variant: MilaButtonVariant.text,
                expand: false,
                onPressed: online && !_sharing
                    ? () => unawaited(_share())
                    : null,
              ),
              MilaButton(
                label: l10n.dateDayShareStop,
                variant: MilaButtonVariant.text,
                expand: false,
                onPressed: online && !_sharing
                    ? () => unawaited(_stopSharing())
                    : null,
              ),
            ],
          ),
        if (error != null || note != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              liveRegion: true,
              // Selectable, so that an unshared link can still be taken.
              child: SelectableText(
                error != null ? errorText(error, l10n) : note!,
                style: type.small.copyWith(
                  color: error != null ? colors.danger : colors.ink2,
                ),
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: colors.hairline)),
          ),
          child: const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _checkinRow(
    AppLocalizations l10n,
    DateCard date,
    CheckinState checkin,
    DateTime now,
  ) {
    final starts = date.slot!.startsAt;
    final due = date.checkin?.dueAt ?? starts.add(_dueAfter);
    final opens = starts;
    final answer = checkin.sent?.checkin.answer ?? date.checkin?.answer;
    final at = checkin.sent?.checkin.answeredAt ?? date.checkin?.answeredAt;

    if (checkin.waiting.isNotEmpty) {
      return MilaRow(
        title: l10n.dateDaySending,
        subtitle: checkin.retrying ? l10n.dateDayUnsent : null,
      );
    }
    // Help asked for days ahead and taken back is not the date's check-in.
    if (answer != null &&
        at != null &&
        (answer == CheckinAnswer.needHelp || !at.isBefore(starts))) {
      final time = formatTime(at);
      return MilaRow(
        title: switch (answer) {
          CheckinAnswer.allGood => l10n.dateDayCheckedIn(time),
          CheckinAnswer.left => l10n.dateDayCheckedLeft(time),
          CheckinAnswer.needHelp => l10n.dateDayAskedHelp(time),
        },
      );
    }
    if (now.isAfter(starts.add(_closesAfter))) {
      return MilaRow(title: l10n.dateDayCheckinClosed);
    }

    final time = formatTime(due);
    final permission = _permission;
    // Past its time there is nothing left to remind about.
    final hint = !due.isAfter(now)
        ? null
        : switch (permission) {
            PushPermission.granted => l10n.dateDayReminderOn(time),
            PushPermission.notAsked => l10n.dateDayReminderAsk,
            PushPermission.denied => l10n.dateDayReminderDenied,
            PushPermission.unavailable => l10n.dateDayReminderNone(time),
            null => null,
          };
    return MilaRow(
      title: l10n.dateDayCheckinAt(time),
      subtitle: [
        if (now.isBefore(opens)) l10n.dateDayCheckinOpens(formatTime(opens)),
        ?hint,
      ].join(' '),
      trailing: hint != null && permission == PushPermission.notAsked
          ? MilaButton(
              label: l10n.dateDayReminderTurnOn,
              variant: MilaButtonVariant.outlineOnDark,
              expand: false,
              height: 48,
              onPressed: () => unawaited(_allowReminders()),
            )
          : null,
    );
  }

  Widget _actions(
    BuildContext context,
    AppLocalizations l10n,
    DateCard? date,
    DateTime now,
    String number, {
    required bool helped,
  }) {
    final colors = context.colors;
    final starts = date?.slot?.startsAt;
    final open =
        date != null &&
        starts != null &&
        date.status != DateStatus.cancelled &&
        !now.isBefore(starts) &&
        !now.isAfter(starts.add(_closesAfter));
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;

    final tell = _canTell(date, now);
    final help = MilaButton(
      label: l10n.dateDayHelp,
      variant: MilaButtonVariant.accent,
      onPressed: () => _help(tell: tell),
    );
    final note = Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        tell ? l10n.dateDayHelpNote(number) : l10n.dateDayHelpCallOnly(number),
        textAlign: TextAlign.center,
        style: context.type.label.copyWith(color: colors.ink2),
      ),
    );
    if (date == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [help, note],
      );
    }
    final okay = MilaButton(
      label: l10n.dateDayOkay,
      variant: MilaButtonVariant.white,
      onPressed: open || helped ? () => _answer(CheckinAnswer.allGood) : null,
    );
    final gone = MilaButton(
      label: l10n.dateDayIveLeft,
      variant: MilaButtonVariant.outlineOnDark,
      onPressed: open ? () => _answer(CheckinAnswer.left) : null,
    );
    // Help is lowest, so it stays in view when the actions have to scroll.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        okay,
        const SizedBox(height: 10),
        if (stacked) ...[
          gone,
          const SizedBox(height: 10),
          help,
        ] else
          Row(
            children: [
              Expanded(child: gone),
              const SizedBox(width: 10),
              Expanded(child: help),
            ],
          ),
        note,
      ],
    );
  }
}
