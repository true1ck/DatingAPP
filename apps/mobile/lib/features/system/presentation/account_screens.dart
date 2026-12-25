/// A closed account, and a deleted one still inside its 30 days.
library;

import 'dart:async';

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
  final _email = TextEditingController();
  String? _emailError;
  String? _answerTo;
  bool _writing = false;
  bool _sending = false;
  String? _error;
  String? _reference;

  @override
  void dispose() {
    _message.dispose();
    _email.dispose();
    super.dispose();
  }

  static final _address = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  /// Opens the form, with the address already on the account if there is one.
  Future<void> _write() async {
    setState(() => _writing = true);
    final held = await Result.guard(
      () => ref.read(accountRepositoryProvider).privateDetails(),
    );
    if (!mounted || _email.text.isNotEmpty) return;
    if (held case Ok(:final value)) _email.text = value.email ?? '';
  }

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context);
    final text = _message.text.trim();
    final email = _email.text.trim();
    final addressed = _address.hasMatch(email);
    final long = text.length >= _minLength;
    setState(() {
      _error = long ? null : l10n.systemMessageTooShort;
      _emailError = addressed ? null : l10n.systemEmailNeeded;
    });
    if (!long || !addressed) return;
    setState(() => _sending = true);
    final result = await Result.guard(() async {
      final account = ref.read(accountRepositoryProvider);
      // First, so that the acknowledgement goes there too.
      await account.updateEmail(email);
      return await account.contactSupport(SupportTopic.appeal, text);
    });
    if (!mounted) return;
    setState(() {
      _sending = false;
      switch (result) {
        case Ok(:final value):
          _reference = value;
          _answerTo = email;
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
              l10n.systemSentTo(reference, _answerTo ?? ''),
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
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            autocorrect: false,
            decoration: InputDecoration(
              labelText: l10n.systemEmailLabel,
              helperText: l10n.systemEmailWhy,
              helperMaxLines: 3,
              errorText: _emailError,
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
            onPressed: () => unawaited(_write()),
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
    final erasing = session is SignedIn && session.onboarding.erasing;
    final error = _error;
    return SystemPage(
      title: l10n.systemRestoreTitle,
      children: [
        Text(
          erasing
              ? l10n.systemRestoreErasing
              : date == null
              ? l10n.systemRestoreBodySoon
              : l10n.systemRestoreBody(formatPlainDate(date)),
          textAlign: TextAlign.center,
        ),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(error, textAlign: TextAlign.center),
          ),
        if (!erasing)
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
