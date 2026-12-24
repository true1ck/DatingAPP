/// What the member has written to Mila, with the answers, and a way to answer
/// back.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _max = 2000;

String _topic(AppLocalizations l10n, SupportTopic? topic) => switch (topic) {
  SupportTopic.payment => l10n.youTopicPayment,
  SupportTopic.safety => l10n.youTopicSafety,
  SupportTopic.grievance => l10n.youTopicGrievance,
  SupportTopic.privacy => l10n.youTopicPrivacy,
  SupportTopic.appeal => l10n.youTopicAppeal,
  SupportTopic.help || null => l10n.youTopicHelp,
};

Future<void> _refresh(WidgetRef ref) async {
  ref.invalidate(supportThreadsProvider);
  try {
    await ref.read(supportThreadsProvider.future);
  } on AppError {
    // The page says so from the provider's state.
  }
}

String _who(AppLocalizations l10n, SupportMessage message) =>
    message.mine ? l10n.youFromYou : l10n.youFromMila;

class MessagesScreen extends ConsumerWidget {
  const new({this.early = false, super.key});

  /// For someone still joining, who has no You tab.
  final bool early;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return YouPage(
      title: l10n.youMessages,
      backTo: early ? Paths.root : Paths.help,
      onRefresh: () => _refresh(ref),
      children: [
        Loaded<List<SupportThread>>(
          value: ref.watch(supportThreadsProvider),
          onRetry: () => ref.invalidate(supportThreadsProvider),
          builder: (threads) => threads.isEmpty
              ? EmptyBlock(
                  title: l10n.youMessagesEmpty,
                  message: l10n.youMessagesEmptyHint,
                  actionLabel: l10n.youContactTitle,
                  onAction: () => unawaited(
                    context.push(early ? Paths.earlyContact : Paths.contact),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final thread in threads) _row(context, l10n, thread),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations l10n,
    SupportThread thread,
  ) {
    final last = thread.messages.lastOrNull;
    return MergeSemantics(
      child: MilaRow(
        kicker: '${formatDay(thread.createdAt)} · ${thread.reference}',
        title: _topic(l10n, thread.topic),
        subtitle: last == null
            ? null
            : l10n.youSaid(_who(l10n, last), last.body),
        onTap: () => unawaited(
          context.push(
            early
                ? Paths.earlyMessage(thread.reference)
                : Paths.message(thread.reference),
          ),
        ),
      ),
    );
  }
}

class ThreadScreen extends ConsumerStatefulWidget {
  const new({required this.reference, this.early = false, super.key});

  final String reference;
  final bool early;

  @override
  ConsumerState<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends ConsumerState<ThreadScreen> {
  final _reply = TextEditingController();
  bool _sending = false;
  bool _sent = false;
  AppError? _error;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final body = _reply.text.trim();
    if (_sending || body.isEmpty) return;
    setState(() {
      _sending = true;
      _sent = false;
      _error = null;
    });
    final result = await Result.guard(
      () => ref
          .read(accountRepositoryProvider)
          .replySupport(widget.reference, body),
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      switch (result) {
        case Ok():
          _sent = true;
          _reply.clear();
          ref.invalidate(supportThreadsProvider);
        case Failed(:final error):
          _error = error;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(supportThreadsProvider);
    final thread = value.value
        ?.where((t) => t.reference == widget.reference)
        .firstOrNull;
    final length = _reply.text.trim().characters.length;
    return YouPage(
      title: thread == null ? l10n.youMessages : _topic(l10n, thread.topic),
      subtitle: thread?.reference,
      backTo: widget.early ? Paths.earlyMessages : Paths.messages,
      onRefresh: () => _refresh(ref),
      footer: thread == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error case final error?) ...[
                  Problem(error),
                  const SizedBox(height: 8),
                ],
                MilaButton(
                  label: l10n.youSendReply,
                  loading: _sending,
                  onPressed: length > 0 && length <= _max
                      ? () => unawaited(_send())
                      : null,
                ),
              ],
            ),
      children: [
        Loaded<List<SupportThread>>(
          value: value,
          onRetry: () => ref.invalidate(supportThreadsProvider),
          builder: (_) => thread == null
              ? Note(l10n.youThreadGone)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final message in thread.messages)
                      _said(context, l10n, message),
                    if (thread.closed) Note(l10n.youThreadClosed),
                    if (_sent)
                      Semantics(
                        liveRegion: true,
                        child: Note(l10n.youReplySent),
                      ),
                    const SizedBox(height: 16),
                    MilaField(
                      controller: _reply,
                      label: l10n.youReplyLabel,
                      maxLength: _max,
                      counterLabel: l10n.youMessageCounter,
                      minLines: 2,
                      maxLines: null,
                      enabled: !_sending,
                      onChanged: (_) => setState(() => _sent = false),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _said(
    BuildContext context,
    AppLocalizations l10n,
    SupportMessage message,
  ) {
    final colors = context.colors;
    final type = context.type;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.youSaidWhen(
                _who(l10n, message),
                formatDay(message.at),
                formatTime(message.at),
              ),
              style: type.label.copyWith(color: colors.ink2),
            ),
            const SizedBox(height: 4),
            Text(message.body, style: type.body.copyWith(color: colors.ink)),
          ],
        ),
      ),
    );
  }
}
