/// The member's invites: how many are left, and what became of the others.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class InvitesScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<InvitesScreen> createState() => _InvitesScreenState();
}

class _InvitesScreenState extends ConsumerState<InvitesScreen> {
  bool _making = false;
  bool _copied = false;
  bool _unsent = false;
  AppError? _error;

  Future<void> _share(String code) async {
    final l10n = AppLocalizations.of(context);
    final site = ref.read(configProvider).value?.siteUrl ?? '';
    final outcome = await ref
        .read(sharerProvider)
        .text(
          site.isEmpty
              ? l10n.youInviteCode(code)
              : l10n.youInviteMessage('$site/i/$code'),
        );
    if (!mounted) return;
    setState(() {
      _copied = outcome == ShareOutcome.copied;
      _unsent = outcome == ShareOutcome.failed;
    });
  }

  Future<void> _create() async {
    if (_making) return;
    // Long enough that the second tap of a double tap finds the button busy,
    // however quickly the server answers.
    final pause = Future<void>.delayed(const Duration(seconds: 1));
    setState(() {
      _making = true;
      _copied = false;
      _unsent = false;
      _error = null;
    });
    final repository = ref.read(accountRepositoryProvider);
    final result = await Result.guard(repository.createInvite);
    if (!mounted) return;
    ref
      ..invalidate(invitesProvider)
      ..invalidate(meProvider);
    switch (result) {
      case Failed(:final error):
        setState(() => _error = error);
      case Ok(:final value):
        await _share(value.code);
    }
    await pause;
    if (mounted) setState(() => _making = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final left = ref.watch(meProvider).value?.invitesLeft;
    final now = ref.watch(clockProvider)();
    return YouPage(
      title: l10n.youInvitesTitle,
      subtitle: left == null ? null : l10n.youInvitesLeft(left),
      // With none left there is nothing to press: the line above says so.
      footer: left == 0 && !_making
          ? null
          : MilaButton(
              label: l10n.youInvite,
              loading: _making,
              onPressed: (left ?? 0) > 0 ? () => unawaited(_create()) : null,
            ),
      children: [
        if (_copied) Note(l10n.youCopied),
        if (_unsent) Note(l10n.youInviteNotCopied),
        if (_error case final error?) Problem(error),
        Loaded<List<InviteRecord>>(
          value: ref.watch(invitesProvider),
          onRetry: () => ref
            ..invalidate(invitesProvider)
            ..invalidate(meProvider),
          builder: (invites) => invites.isEmpty
              ? EmptyBlock(
                  title: l10n.youInvitesEmpty,
                  message: l10n.youInvitesEmptyHint,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final invite in invites)
                      MilaRow(
                        title: invite.code,
                        subtitle: invite.redeemedAt != null
                            ? l10n.youInviteUsed(formatDay(invite.redeemedAt!))
                            : invite.expiresAt.isAfter(now)
                            ? l10n.youInviteOpen(formatDay(invite.expiresAt))
                            : l10n.youInviteExpired,
                        trailing:
                            invite.redeemedAt == null &&
                                invite.expiresAt.isAfter(now)
                            ? MilaButton(
                                label: l10n.youSend,
                                variant: MilaButtonVariant.outline,
                                expand: false,
                                height: 48,
                                onPressed: () => unawaited(_share(invite.code)),
                              )
                            : null,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
