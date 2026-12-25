/// A closed account, and a deleted one still inside its 30 days.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/system/application/answers.dart';
import 'package:mila/features/system/presentation/system_page.dart';
import 'package:mila/l10n/app_localizations.dart';

class BlockedScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends ConsumerState<BlockedScreen> {
  static const _minLength = 10;
  static const _maxLength = 2000;

  final _message = TextEditingController();
  bool _writing = false;
  bool _sending = false;
  String? _error;
  String? _reference;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context);
    final text = _message.text.trim();
    if (text.length < _minLength) {
      setState(() => _error = l10n.systemMessageTooShort);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final result = await Result.guard(
      () => ref
          .read(accountRepositoryProvider)
          .contactSupport(SupportTopic.appeal, text),
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      switch (result) {
        case Ok(:final value):
          _reference = value;
          ref.invalidate(closedThreadsProvider);
        case Failed(:final error):
          _error = errorText(error, l10n);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reference = _reference;
    final threads = ref.watch(closedThreadsProvider).value ?? const [];
    // Only the ones with something of ours to read.
    final answered = [
      for (final thread in threads)
        if (thread.messages.any((message) => !message.mine)) thread,
    ];
    return SystemPage(
      title: l10n.systemBlockedTitle,
      children: [
        Text(l10n.systemBlockedBody, textAlign: TextAlign.center),
        if (reference != null)
          Semantics(
            liveRegion: true,
            child: Text(
              l10n.systemSent(reference),
              textAlign: TextAlign.center,
            ),
          )
        else if (_writing) ...[
          TextField(
            controller: _message,
            minLines: 4,
            maxLines: 8,
            maxLength: _maxLength,
            decoration: InputDecoration(
              labelText: l10n.systemMessageLabel,
              errorText: _error,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
          ),
          FilledButton(
            onPressed: _sending ? null : _send,
            child: Text(l10n.systemSend),
          ),
        ] else
          FilledButton(
            onPressed: () => setState(() => _writing = true),
            child: Text(l10n.systemWriteToUs),
          ),
        for (final thread in answered) ...[
          const Divider(),
          Text(thread.reference, style: Theme.of(context).textTheme.labelLarge),
          for (final message in thread.messages)
            MergeSemantics(
              child: Text(
                message.mine
                    ? l10n.systemYouWrote(formatDay(message.at), message.body)
                    : l10n.systemWeWrote(formatDay(message.at), message.body),
              ),
            ),
        ],
        if (threads.isNotEmpty)
          TextButton(
            onPressed: () => ref.invalidate(closedThreadsProvider),
            child: Text(l10n.systemCheckReplies),
          ),
        TextButton(
          onPressed: () => ref.read(sessionProvider.notifier).signOut(),
          child: Text(l10n.systemSignOut),
        ),
      ],
    );
  }
}

class RestoreScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  bool _working = false;
  String? _error;

  Future<void> _restore() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _working = true;
      _error = null;
    });
    final result = await Result.guard(() async {
      await ref.read(onboardingRepositoryProvider).restoreAccount();
      if (mounted) await goToNextStep(context, ref);
    });
    if (!mounted) return;
    setState(() {
      _working = false;
      if (result case Failed(:final error)) _error = errorText(error, l10n);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(sessionProvider);
    final date = session is SignedIn ? session.onboarding.hardDeleteOn : null;
    final error = _error;
    return SystemPage(
      title: l10n.systemRestoreTitle,
      children: [
        Text(
          date == null
              ? l10n.systemRestoreBodySoon
              : l10n.systemRestoreBody(formatPlainDate(date)),
          textAlign: TextAlign.center,
        ),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(error, textAlign: TextAlign.center),
          ),
        FilledButton(
          onPressed: _working ? null : _restore,
          child: Text(l10n.systemRestoreButton),
        ),
        TextButton(
          onPressed: () => ref.read(sessionProvider.notifier).signOut(),
          child: Text(l10n.systemRestoreLeave),
        ),
      ],
    );
  }
}
