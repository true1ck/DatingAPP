/// Report or block, from anywhere a person appears. The emergency number comes
/// first; the person is never told who reported them.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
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
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/dates_revision.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _detailsMax = 1000;

/// These end contact between the two even without a block.
const Set<ReportCategory> _severe = {
  ReportCategory.fake,
  ReportCategory.scam,
  ReportCategory.harassment,
  ReportCategory.safety,
  ReportCategory.underage,
};

enum _Stage { form, confirmBlock, reported, blocked }

/// A date with this person, still to come, that the member has paid for: what
/// stopping contact does to the money is said before the button.
final FutureProviderFamily<DateCard?, String> _paidPlanProvider = FutureProvider
    .autoDispose
    .family<DateCard?, String>((ref, userId) async {
      final dates = await ref.watch(datesRepositoryProvider).dates();
      for (final date in dates.upcoming) {
        if (date.other.id == userId &&
            date.payment?.status == PaymentStatus.captured &&
            date.cancelPolicy.canCancel) {
          return date;
        }
      }
      return null;
    });

/// Whether a date's time has come, so that "they didn't come" can be true.
final FutureProviderFamily<bool, String> _startedProvider = FutureProvider
    .autoDispose
    .family<bool, String>((ref, dateId) async {
      final date = await ref.watch(datesRepositoryProvider).date(dateId);
      final starts = date.slot?.startsAt;
      return starts != null && !ref.watch(clockProvider)().isBefore(starts);
    });

class ReportSheet extends ConsumerStatefulWidget {
  const new({
    required this.type,
    required this.contextId,
    required this.userId,
    this.name,
    this.more = false,
    super.key,
  });

  /// Where the person was met. Null, or an empty id, if the address is broken.
  final ContextType? type;
  final String contextId;
  final String userId;

  /// Their first name, when the screen behind knows it.
  final String? name;

  /// Adding to the report just made: contact has already ended.
  final bool more;

  @override
  ConsumerState<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends ConsumerState<ReportSheet> {
  final _details = TextEditingController();
  final GlobalKey _detailsKey = GlobalKey();
  final Map<ReportCategory, GlobalKey> _reasonKeys = {
    for (final value in ReportCategory.values) value: GlobalKey(),
  };
  _Stage _stage = _Stage.form;
  late ReportCategory? _category = widget.more ? ReportCategory.safety : null;
  bool _alsoBlock = true;
  bool _busy = false;
  AppError? _error;
  String? _reference;
  bool _added = false;

  /// The two are no longer in contact, so their screens are left behind.
  bool _ended = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _report(ContextType type, ReportCategory category) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final details = _details.text.trim();
    final result = await Result.guard(
      () => ref
          .read(safetyRepositoryProvider)
          .report(
            reportedId: widget.userId,
            contextType: type,
            contextId: widget.contextId,
            category: category,
            details: details.isEmpty ? null : details,
            alsoBlock: _alsoBlock,
          ),
    );
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        ref.read(analyticsProvider).track(AnalyticsEvent.reportFiled, {
          'category': category.wire,
          'context_type': type.wire,
        });
        final ended = _alsoBlock || _severe.contains(category);
        if (ended) _changed();
        TapGuard.screenChanged();
        setState(() {
          _busy = false;
          _ended = ended;
          _reference = value.reference;
          _added = value.added;
          _stage = _Stage.reported;
        });
      case Failed(:final error):
        setState(() {
          _busy = false;
          _error = error;
        });
    }
  }

  Future<void> _block() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await Result.guard(
      () => ref.read(safetyRepositoryProvider).block(widget.userId),
    );
    if (!mounted) return;
    switch (result) {
      case Ok():
        _changed();
        TapGuard.screenChanged();
        setState(() {
          _busy = false;
          _ended = true;
          _stage = _Stage.blocked;
        });
      case Failed(:final error):
        setState(() {
          _busy = false;
          _error = error;
        });
    }
  }

  /// Picking a reason grows the buttons below it: the box for what happened is
  /// brought back into view, but never so far that the reason just ticked
  /// leaves it. A wrong tap must be seen before the report is sent.
  void _choose(ReportCategory value) {
    setState(() => _category = value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final field = _detailsKey.currentContext?.findRenderObject();
      final context = _reasonKeys[value]?.currentContext;
      final reason = context?.findRenderObject();
      if (field == null || context == null || reason == null) return;
      final position = Scrollable.of(context).position;
      final viewport = RenderAbstractViewport.of(reason);
      final target = math
          .min(
            math.max(
              position.pixels,
              viewport.getOffsetToReveal(field, 1).offset,
            ),
            viewport.getOffsetToReveal(reason, 0).offset,
          )
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      final duration = MilaMotion.of(context, MilaMotion.toggle);
      if (duration == Duration.zero) {
        position.jumpTo(target);
      } else {
        unawaited(
          position.animateTo(target, duration: duration, curve: Curves.easeOut),
        );
      }
    });
  }

  /// What happens to the member's date pass if contact ends now, or null when
  /// there is none. A serious report returns it; a block follows the usual
  /// rule for whoever cancels.
  String? _money(AppLocalizations l10n, {required bool severe}) {
    final date = ref.watch(_paidPlanProvider(widget.userId)).value;
    if (date == null) return null;
    final price = formatPaise(date.payment!.amountPaise);
    if (severe) return l10n.reportRefundFull(price);
    return switch (date.cancelPolicy.refundIfICancelNow) {
      RefundIfCancel.full => l10n.reportRefundFull(price),
      RefundIfCancel.none => l10n.reportRefundNone(price),
      _ => null,
    };
  }

  /// Lists behind the sheet read again.
  void _changed() {
    ref.read(listsStaleProvider.notifier).mark();
    // Ending contact cancels a date and closes its chat.
    ref.read(datesRevisionProvider.notifier).bump();
    unawaited(ref.read(badgesProvider.notifier).refresh());
  }

  void _close() {
    final router = GoRouter.of(context);
    final ended = _ended;
    final type = widget.type;
    context.pop();
    if (!ended) return;
    final leave = switch (type) {
      ContextType.intro || ContextType.profile || null => Paths.intros,
      ContextType.chat ||
      ContextType.date ||
      ContextType.feedback => Paths.dates,
      // An event's picks show many people: the grid reads again without this
      // one, and the member stays where they were.
      ContextType.event => null,
    };
    // Someone asked to agree again is on a safety screen, and stays there.
    final session = ref.read(sessionProvider);
    final askedAgain = session is SignedIn && session.onboarding.mustAgreeAgain;
    if (leave != null && !askedAgain) router.go(leave);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final type = widget.type;
    if (type == null || widget.userId.isEmpty) {
      return MilaSheet(
        title: l10n.reportTitle,
        primaryAction: MilaButton(label: l10n.coreClose, onPressed: _close),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Emergency(),
            const SizedBox(height: 16),
            Text(l10n.reportBroken),
          ],
        ),
      );
    }
    final who = widget.name ?? l10n.reportThisPerson;
    final done = _stage == _Stage.reported || _stage == _Stage.blocked;
    return PopScope(
      // Once sent, every way of closing goes the same way.
      canPop: !done,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: switch (_stage) {
        _Stage.form => _form(context, l10n, type, who),
        _Stage.confirmBlock => _confirm(context, l10n, who),
        _Stage.reported => MilaSheet(
          title: _added ? l10n.reportAddedTitle : l10n.reportSentTitle,
          primaryAction: MilaButton(label: l10n.reportDone, onPressed: _close),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Emergency(),
              const SizedBox(height: 16),
              _Say(l10n.reportReference(_reference!), live: true),
              const SizedBox(height: 8),
              _Say(_ended ? l10n.reportSentEnded(who) : l10n.reportSentKept),
              const SizedBox(height: 8),
              _Say(l10n.reportSentFollow, quiet: true),
            ],
          ),
        ),
        _Stage.blocked => MilaSheet(
          title: l10n.reportBlockedTitle(who),
          primaryAction: MilaButton(label: l10n.reportDone, onPressed: _close),
          child: _Say(l10n.reportBlockedMessage, live: true),
        ),
      },
    );
  }

  Widget _form(
    BuildContext context,
    AppLocalizations l10n,
    ContextType type,
    String who,
  ) {
    final colors = context.colors;
    final style = context.type.body;
    final category = _category;
    final online = ref.watch(connectivityProvider);
    final age = ref.watch(configProvider).value?.minJoinAge ?? 21;
    final error = _error;
    // Feedback opens only after a date; a date can be reported before it.
    final about =
        type == ContextType.feedback ||
        (type == ContextType.date &&
            (ref.watch(_startedProvider(widget.contextId)).value ?? false));

    String label(ReportCategory value) => switch (value) {
      ReportCategory.fake => l10n.reportFake,
      ReportCategory.scam => l10n.reportScam,
      ReportCategory.harassment => l10n.reportHarassment,
      ReportCategory.safety => l10n.reportSafety,
      ReportCategory.underage => l10n.reportUnderage('$age'),
      ReportCategory.inappropriate => l10n.reportInappropriate,
      ReportCategory.noShow => l10n.reportNoShow,
      ReportCategory.other => l10n.reportOther,
    };

    // These end contact whatever is ticked, so there is nothing to tick.
    final severe = category != null && _severe.contains(category);
    final more = widget.more;
    final money = !more && category != null && (severe || _alsoBlock)
        ? _money(l10n, severe: severe)
        : null;
    String withMoney(String text) => money == null ? text : '$text $money';

    return MilaSheet(
      title: more ? l10n.reportMoreTitle : l10n.reportHeading(who),
      closeLabel: l10n.coreClose,
      // The block that goes with a report, and why one did not go, stay beside
      // the button: the list of reasons is longer than most screens.
      primaryAction: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null)
            _Say(errorText(error, l10n), danger: true, live: true)
          else if (!online)
            _Say(l10n.reportOffline, quiet: true),
          // Nothing to say until there is a reason, and the reasons need the
          // room. Adding to a report changes nothing between the two.
          if (more)
            const SizedBox.shrink()
          else if (severe)
            _Say(withMoney(l10n.reportEffectSevere(who)), live: true)
          else if (category != null)
            CheckRow(
              title: l10n.reportAlsoBlock(who),
              subtitle: _alsoBlock
                  ? withMoney(l10n.reportEffectBlock(who))
                  : l10n.reportEffectNone,
              checked: _alsoBlock,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _alsoBlock = value),
            ),
          const SizedBox(height: 8),
          MilaButton(
            label: more ? l10n.reportMoreSend : l10n.reportSend,
            variant: MilaButtonVariant.destructive,
            loading: _busy,
            onPressed:
                category == null ||
                    _details.text.trim().characters.length > _detailsMax
                ? null
                : () => unawaited(_report(type, category)),
          ),
        ],
      ),
      secondaryAction: more
          ? null
          : MilaButton(
              label: l10n.reportBlockOnly,
              variant: MilaButtonVariant.text,
              onPressed: _busy
                  ? null
                  : () {
                      // "Block" must not take a second tap meant for this.
                      TapGuard.screenChanged();
                      setState(() {
                        _stage = _Stage.confirmBlock;
                        _error = null;
                      });
                    },
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Emergency(),
          const SizedBox(height: 12),
          Text(l10n.reportNotTold, style: style.copyWith(color: colors.ink2)),
          const SizedBox(height: 8),
          for (final value in ReportCategory.values)
            if (about || value != ReportCategory.noShow)
              RadioRow(
                key: _reasonKeys[value],
                title: label(value),
                selected: value == category,
                onTap: _busy ? null : () => _choose(value),
              ),
          const SizedBox(height: 16),
          MilaField(
            key: _detailsKey,
            controller: _details,
            label: l10n.reportDetails,
            maxLength: _detailsMax,
            counterLabel: l10n.reportDetailsCounter,
            minLines: 2,
            maxLines: null,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
    );
  }

  Widget _confirm(BuildContext context, AppLocalizations l10n, String who) {
    final error = _error;
    final money = _money(l10n, severe: false);
    return MilaSheet(
      title: l10n.reportBlockTitle(who),
      closeLabel: l10n.coreClose,
      primaryAction: MilaButton(
        label: l10n.reportBlock,
        variant: MilaButtonVariant.destructive,
        loading: _busy,
        onPressed: () => unawaited(_block()),
      ),
      secondaryAction: MilaButton(
        label: l10n.reportBack,
        variant: MilaButtonVariant.text,
        onPressed: _busy
            ? null
            : () => setState(() {
                _stage = _Stage.form;
                _error = null;
              }),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Say(l10n.reportBlockMessage(who)),
          if (money != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _Say(money, live: true),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _Say(errorText(error, l10n), danger: true, live: true),
            ),
        ],
      ),
    );
  }
}

class _Say extends StatelessWidget {
  const new(
    this.text, {
    this.live = false,
    this.quiet = false,
    this.danger = false,
  });

  final String text;
  final bool live;
  final bool quiet;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: live,
      child: Text(
        text,
        style: context.type.body.copyWith(
          color: danger
              ? colors.danger
              : quiet
              ? colors.ink2
              : colors.ink,
        ),
      ),
    );
  }
}

/// "In danger now?" and the call, which needs no connection.
class _Emergency extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final number = ref.watch(configProvider).value?.emergencyNumber ?? '112';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.soft,
        borderRadius: MilaBorders.sheet,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: MilaRow(
          title: l10n.reportDanger(number),
          divider: false,
          trailing: MilaButton(
            label: l10n.reportCall,
            semanticLabel: l10n.reportCallNumber(number),
            variant: MilaButtonVariant.outline,
            expand: false,
            height: 48,
            onPressed: () => unawaited(ref.read(diallerProvider).call(number)),
          ),
        ),
      ),
    );
  }
}
