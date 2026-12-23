/// The people this member has blocked.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class BlockedPeopleScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<BlockedPeopleScreen> createState() =>
      _BlockedPeopleScreenState();
}

class _BlockedPeopleScreenState extends ConsumerState<BlockedPeopleScreen> {
  String? _busy;
  AppError? _error;

  Future<void> _unblock(String id) async {
    setState(() {
      _busy = id;
      _error = null;
    });
    final repository = ref.read(safetyRepositoryProvider);
    final result = await Result.guard(() => repository.unblock(id));
    if (!mounted) return;
    if (result case Ok()) ref.read(listsStaleProvider.notifier).mark();
    ref.invalidate(blocksProvider);
    setState(() {
      _busy = null;
      if (result case Failed(:final error)) _error = error;
    });
  }

  void _ask(BlockedMember member, String name) => unawaited(
    showMilaSheet<void>(
      context,
      closeLabel: AppLocalizations.of(context).coreClose,
      builder: (sheet) {
        final l10n = AppLocalizations.of(sheet);
        return MilaSheet(
          title: l10n.youUnblockTitle(name),
          primaryAction: MilaButton(
            label: l10n.youUnblock,
            onPressed: () {
              Navigator.of(sheet).pop();
              unawaited(_unblock(member.id));
            },
          ),
          secondaryAction: MilaButton(
            label: l10n.youKeepBlocked,
            variant: MilaButtonVariant.text,
            onPressed: () => Navigator.of(sheet).pop(),
          ),
          child: Note(l10n.youUnblockMessage),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return YouPage(
      title: l10n.youBlockedTitle,
      backTo: Paths.privacy,
      children: [
        if (_error case final error?) Problem(error),
        Loaded<List<BlockedMember>>(
          value: ref.watch(blocksProvider),
          onRetry: () => ref.invalidate(blocksProvider),
          builder: (blocked) => blocked.isEmpty
              ? EmptyBlock(
                  title: l10n.youBlockedEmpty,
                  message: l10n.youBlockedEmptyHint,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final member in blocked) _row(l10n, member)],
                ),
        ),
      ],
    );
  }

  Widget _row(AppLocalizations l10n, BlockedMember member) {
    final name = member.firstName.isEmpty ? l10n.youSomeone : member.firstName;
    return MilaRow(
      title: name,
      subtitle: l10n.youBlockedOn(formatDay(member.blockedAt)),
      trailing: MilaButton(
        label: l10n.youUnblock,
        semanticLabel: l10n.youUnblockName(name),
        variant: MilaButtonVariant.outline,
        expand: false,
        height: 48,
        loading: _busy == member.id,
        onPressed: _busy == null ? () => _ask(member, name) : null,
      ),
    );
  }
}
