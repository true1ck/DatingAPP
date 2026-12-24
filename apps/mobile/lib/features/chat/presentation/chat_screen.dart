/// The chat of one date.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show IconButton;
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/session.dart';
import 'package:mila/domain/chat.dart';
import 'package:mila/domain/date.dart';
import 'package:mila/domain/safety.dart';
import 'package:mila/features/chat/application/chat_controller.dart';
import 'package:mila/features/chat/application/outbox.dart';
import 'package:mila/features/chat/presentation/composer.dart';
import 'package:mila/features/chat/presentation/message_list.dart';
import 'package:mila/features/chat/presentation/safety_sheet.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const new(this.dateId, {super.key});

  final String dateId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _scroll = ScrollController();
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) => ref
          .read(chatProvider(widget.dateId).notifier)
          .seen(visible: state == AppLifecycleState.resumed),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _back() =>
      context.canPop() ? context.pop() : context.go(Paths.date(widget.dateId));

  void _send(String text) {
    ref.read(chatProvider(widget.dateId).notifier).send(text);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final dateId = widget.dateId;
    final chat = ref.watch(chatProvider(dateId));
    final controller = ref.read(chatProvider(dateId).notifier);
    final conversation = chat.conversation;

    if (conversation == null) {
      final error = chat.error;
      return MilaScaffold(
        onBack: _back,
        backLabel: l10n.chatBack,
        body: switch (error) {
          RuleError(code: 'not_found') => EmptyBlock(
            title: l10n.chatGoneTitle,
            message: l10n.chatGoneMessage,
          ),
          final error? => ErrorBlock(
            message: errorText(error, l10n),
            retryLabel: l10n.coreRetry,
            onRetry: () => unawaited(controller.load()),
          ),
          null when chat.loaded => EmptyBlock(
            title: l10n.chatNotYetTitle,
            message: l10n.chatNotYetMessage,
          ),
          null => SkeletonRows(semanticLabel: l10n.chatLoading),
        },
      );
    }

    final now = ref.watch(clockProvider)();
    final me = ref.watch(sessionProvider.select((session) => session.userId));
    final pending = [
      for (final item in ref.watch(chatOutboxProvider))
        if (item.conversationId == conversation.id) item,
    ];
    final date = chat.date;
    final closesAt = conversation.closesAt;
    final closed =
        conversation.closedAt != null ||
        (closesAt != null && !now.isBefore(closesAt));
    final open = conversation.isOpen && !closed;
    final name = conversation.other.firstName;
    final askAgain =
        date?.step == DateStep.feedbackDue &&
        !(date?.feedbackGiven ?? true) &&
        !conversation.other.isBlank;

    return MilaScaffold(
      scroll: false,
      padded: false,
      footer: open
          ? Composer(onSend: _send)
          : Semantics(
              liveRegion: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    closed ? l10n.chatClosed : l10n.chatUnavailable,
                    textAlign: TextAlign.center,
                    style: context.type.bodyStrong.copyWith(
                      color: context.colors.ink,
                    ),
                  ),
                  if (conversation.readOnlyUntil case final until? when closed)
                    Text(
                      l10n.chatReadUntil(formatDate(until)),
                      textAlign: TextAlign.center,
                      style: context.type.small.copyWith(
                        color: context.colors.ink2,
                      ),
                    ),
                ],
              ),
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            conversation: conversation,
            slot: date?.slot,
            onBack: _back,
            onSafety: () => unawaited(
              showChatSafety(
                context,
                dateId: dateId,
                conversationId: conversation.id,
                otherId: conversation.other.id,
                otherName: conversation.other.isBlank ? null : name,
                dateIsOn:
                    date?.step == DateStep.booked ||
                    date?.step == DateStep.today,
              ),
            ),
          ),
          Expanded(
            child: MessageList(
              messages: chat.messages,
              pending: pending,
              me: me,
              otherName: name,
              greet: open,
              now: now,
              hasMore: chat.hasMore,
              olderFailed: chat.olderFailed,
              onLoadOlder: () => unawaited(controller.loadOlder()),
              onRetry: (id) => unawaited(controller.retry(id)),
              openUntil: open ? closesAt : null,
              controller: _scroll,
              onReport: () => unawaited(
                context.push(
                  Paths.report(
                    context: ContextType.chat,
                    contextId: conversation.id,
                    userId: conversation.other.id,
                  ),
                  extra: conversation.other.isBlank ? null : name,
                ),
              ),
              after: askAgain
                  ? MilaRow(
                      title: l10n.chatMeetAgain(name),
                      subtitle: l10n.chatMeetAgainHint,
                      onTap: () => context.go(Paths.feedback(dateId)),
                      divider: false,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Who this is, when you are meeting, and the safety button.
class _Header extends ConsumerWidget {
  const new({
    required this.conversation,
    required this.slot,
    required this.onBack,
    required this.onSafety,
  });

  final Conversation conversation;
  final Slot? slot;
  final VoidCallback onBack;
  final VoidCallback onSafety;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final other = conversation.other;
    final photo = other.photo;
    final path = photo == null || photo.locked ? null : photo.path;
    final image = path == null
        ? null
        : ref.watch(photoProvider((path: path, small: true))).value;
    final name = other.firstName;
    final meeting = slot;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.hairline)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(context.screenPadding - 14, 4, 6, 4),
        child: Row(
          children: [
            IconButton(
              onPressed: onBack,
              tooltip: l10n.chatBack,
              icon: MilaIcon(MilaIcons.back, size: 24, color: colors.ink),
            ),
            if (!MilaWindow.of(context).short) ...[
              ExcludeSemantics(
                child: MilaThumb(
                  image: image,
                  size: 36,
                  circle: true,
                  initial: name.isEmpty ? null : name.characters.first,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Semantics(
                header: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.bodyStrong.copyWith(color: colors.ink),
                    ),
                    if (meeting != null)
                      Text(
                        l10n.chatMeeting(
                          formatDay(meeting.startsAt),
                          formatTime(meeting.startsAt),
                          meeting.venue.name,
                        ),
                        // Large text leaves the room to the messages.
                        maxLines:
                            MediaQuery.textScalerOf(context).scale(10) > 13
                            ? 1
                            : 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.small.copyWith(color: colors.ink2),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              onPressed: onSafety,
              tooltip: l10n.chatSafetyTitle,
              icon: MilaIcon(MilaIcons.shield, size: 24, color: colors.ink),
            ),
          ],
        ),
      ),
    );
  }
}
