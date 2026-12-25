/// The conversation itself, newest at the bottom.
library;

import 'package:flutter/widgets.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/domain/chat.dart';
import 'package:mila/features/chat/application/outbox.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _radius = Radius.circular(18);

/// Messages from the same person this close together share one time.
const _run = Duration(minutes: 5);

sealed class _Entry {
  const new();
}

final class _Said extends _Entry {
  const new(this.message, {required this.mine, required this.showTime});

  final Message message;
  final bool mine;
  final bool showTime;
}

final class _Sending extends _Entry {
  const new(this.item);

  final Outgoing item;
}

final class _Day extends _Entry {
  const new(this.day);

  final DateTime day;
}

final class _Start extends _Entry {
  const new();
}

final class _After extends _Entry {
  const new(this.child);

  final Widget child;
}

class MessageList extends StatelessWidget {
  const new({
    required this.messages,
    required this.pending,
    required this.me,
    required this.otherName,
    required this.now,
    required this.hasMore,
    required this.olderFailed,
    required this.onLoadOlder,
    required this.onRetry,
    required this.openUntil,
    required this.controller,
    required this.onReport,
    this.after,
    this.greet = true,
    super.key,
  });

  /// Oldest first.
  final List<Message> messages;
  final List<Outgoing> pending;
  final String? me;
  final String otherName;
  final DateTime now;
  final bool hasMore;
  final bool olderFailed;
  final VoidCallback onLoadOlder;
  final ValueChanged<String> onRetry;

  /// Null once the chat no longer takes messages.
  final DateTime? openUntil;
  final ScrollController controller;

  /// Follows the newest message and scrolls with it.
  final Widget? after;

  /// Whether an empty chat asks for a first word: not one that takes none.
  final bool greet;

  /// From the safety words under a message.
  final VoidCallback onReport;

  /// The safety words to show, by message id: once for each run of their
  /// messages, under the last one flagged, about the worst of them.
  Map<String, TipKind> _tips() {
    final tips = <String, TipKind>{};
    String? at;
    var worst = TipKind.number;
    void close() {
      if (at case final id?) tips[id] = worst;
      at = null;
      worst = TipKind.number;
    }

    for (final message in messages) {
      if (message.senderId == me) {
        close();
      } else if (message.tip != null) {
        at = message.id;
        final kind = TipKind.of(message.body);
        if (kind.index < worst.index) worst = kind;
      }
    }
    close();
    return tips;
  }

  static DateTime _dayOf(DateTime instant) {
    final ist = toIst(instant);
    return DateTime.utc(ist.year, ist.month, ist.day);
  }

  /// Newest first, as a reversed list wants them.
  List<_Entry> _entries() {
    final entries = <_Entry>[if (after case final child?) _After(child)];
    final known = {for (final message in messages) message.id};
    for (final item in pending.reversed) {
      if (!known.contains(item.id)) entries.add(_Sending(item));
    }
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      final next = i + 1 < messages.length ? messages[i + 1] : null;
      entries.add(
        _Said(
          message,
          mine: message.senderId == me,
          showTime:
              next == null ||
              next.senderId != message.senderId ||
              next.createdAt.difference(message.createdAt) > _run,
        ),
      );
      final day = _dayOf(message.createdAt);
      final startsDay = i == 0
          ? !hasMore
          : _dayOf(messages[i - 1].createdAt) != day;
      if (startsDay) entries.add(_Day(day));
    }
    return entries..add(const _Start());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final side = context.screenPadding;
    final entries = _entries();
    final tips = _tips();
    final quiet = type.small.copyWith(color: colors.ink2);

    Widget centred(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(text, textAlign: TextAlign.center, style: quiet),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final widest = constraints.maxWidth * 0.78;
        return ListView.builder(
          controller: controller,
          reverse: true,
          padding: EdgeInsets.symmetric(horizontal: side, vertical: 12),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: entries.length,
          itemBuilder: (context, index) => switch (entries[index]) {
            _After(:final child) => child,
            _Said(:final message, :final mine, :final showTime) => _Bubble(
              key: ValueKey(message.id),
              body: message.body,
              mine: mine,
              widest: widest,
              spoken: l10n.chatFrom(
                mine ? l10n.chatYou : otherName,
                formatTime(message.createdAt),
              ),
              below: [
                if (showTime)
                  ExcludeSemantics(
                    child: Text(formatTime(message.createdAt), style: quiet),
                  ),
                if (tips[message.id] case final kind?)
                  _Tip(
                    switch (kind) {
                      TipKind.money => l10n.chatTipMoney,
                      TipKind.link => l10n.chatTipLink,
                      TipKind.elsewhere => l10n.chatTipElsewhere,
                      TipKind.number => l10n.chatTipNumber,
                    },
                    reportLabel: l10n.chatTipReport,
                    onReport: onReport,
                  ),
              ],
            ),
            _Sending(:final item) => _Bubble(
              key: ValueKey(item.id),
              body: item.body,
              mine: true,
              widest: widest,
              spoken: l10n.chatFrom(l10n.chatYou, formatTime(item.createdAt)),
              below: [_Status(item: item, onRetry: () => onRetry(item.id))],
            ),
            _Day(:final day) => Semantics(
              header: true,
              child: centred(switch (_dayOf(now).difference(day).inDays) {
                0 => l10n.chatToday,
                1 => l10n.chatYesterday,
                _ => formatDay(day.subtract(const Duration(hours: 5))),
              }),
            ),
            _Start() when olderFailed => Center(
              child: MilaButton(
                label: l10n.chatOlderRetry,
                variant: MilaButtonVariant.text,
                expand: false,
                onPressed: onLoadOlder,
              ),
            ),
            _Start() when hasMore => _LoadOlder(onLoadOlder),
            _Start() => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Nothing is planned in a chat that has closed.
                if (greet) centred(l10n.chatSafetyTip),
                if (openUntil case final until?)
                  centred(l10n.chatOpenUntil(formatDate(until))),
                if (greet && messages.isEmpty && pending.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Text(
                      l10n.chatEmpty(otherName),
                      textAlign: TextAlign.center,
                      style: type.body.copyWith(color: colors.ink),
                    ),
                  ),
              ],
            ),
          },
        );
      },
    );
  }
}

/// Asks for the page before this one as soon as it scrolls into view.
class _LoadOlder extends StatefulWidget {
  const new(this.load);

  final VoidCallback load;

  @override
  State<_LoadOlder> createState() => _LoadOlderState();
}

class _LoadOlderState extends State<_LoadOlder> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.load();
    });
  }

  @override
  Widget build(BuildContext context) => SkeletonRows(
    semanticLabel: AppLocalizations.of(context).chatLoading,
    count: 1,
  );
}

class _Bubble extends StatelessWidget {
  const new({
    required this.body,
    required this.mine,
    required this.widest,
    required this.spoken,
    required this.below,
    super.key,
  });

  final String body;
  final bool mine;
  final double widest;

  /// Who said it and when, for screen readers.
  final String spoken;
  final List<Widget> below;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const tail = Radius.circular(4);
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widest),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              MergeSemantics(
                child: Semantics(
                  label: spoken,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: mine ? colors.ink : colors.soft,
                      borderRadius: BorderRadiusDirectional.only(
                        topStart: _radius,
                        topEnd: _radius,
                        bottomStart: mine ? _radius : tail,
                        bottomEnd: mine ? tail : _radius,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      child: Text(
                        body,
                        style: context.type.body.copyWith(
                          color: mine ? colors.paper : colors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              ...below,
            ],
          ),
        ),
      ),
    );
  }
}

/// Safety words under a flagged message; only its recipient gets them.
class _Tip extends StatelessWidget {
  const new(this.text, {required this.reportLabel, required this.onReport});

  final String text;
  final String reportLabel;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          MilaIcon(MilaIcons.alert, size: 18, color: colors.danger),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: context.type.small.copyWith(color: colors.ink),
                ),
                MilaButton(
                  label: reportLabel,
                  variant: MilaButtonVariant.text,
                  expand: false,
                  onPressed: onReport,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const new({required this.item, required this.onRetry});

  final Outgoing item;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final style = context.type.small.copyWith(color: colors.ink2);
    final alarm = context.type.small.copyWith(color: colors.danger);
    return switch (item.status) {
      OutgoingStatus.sending => Text(l10n.chatSending, style: style),
      OutgoingStatus.waiting => Text(l10n.chatWaiting, style: style),
      OutgoingStatus.failed => Semantics(
        button: true,
        child: Pressable(
          onTap: onRetry,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: MilaSizes.touch),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              widthFactor: 1,
              heightFactor: 1,
              child: Text(l10n.chatNotSent, style: alarm),
            ),
          ),
        ),
      ),
      OutgoingStatus.rejected => Text(l10n.chatNotSentFinal, style: alarm),
    };
  }
}
