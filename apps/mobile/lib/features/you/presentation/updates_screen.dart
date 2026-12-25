/// Everything the app has told this member, newest first. It is the only copy
/// of a notification that never reached the phone.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/session.dart';
import 'package:mila/core/stale.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class UpdatesScreen extends ConsumerWidget {
  const new({this.backTo = Paths.you, super.key});

  /// Where back goes when the page was opened by its address.
  final String backTo;

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(updatesProvider);
    try {
      await ref.read(updatesProvider.future);
    } on AppError {
      // The page says so from the provider's state.
    }
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    NotificationItem item,
  ) async {
    final router = GoRouter.of(context);
    // Onboarding has moved; the redirect knows where to.
    if (onboardingPushKinds.contains(item.kind)) {
      try {
        await ref.read(sessionProvider.notifier).refresh();
      } on AppError catch (error) {
        logError('onboarding refresh', error.code);
      }
      router.go(Paths.root);
      return;
    }
    final location = _leadsTo(item);
    // Events and the account's standing have no live feed: read them again.
    if (accountPushKinds.contains(item.kind) ||
        location.startsWith('${Paths.events}/')) {
      ref.read(listsStaleProvider.notifier).mark();
    }
    router.go(location);
  }

  /// An answer from Mila is read, and replied to, in the messages; one about
  /// a date opens the date.
  String _leadsTo(NotificationItem item) {
    final location = locationForNotification(item.route);
    if (item.kind != 'staff_message' || location != Paths.updates) {
      return location;
    }
    return backTo == Paths.root ? Paths.earlyMessages : Paths.messages;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(updatesProvider);
    return YouPage(
      title: l10n.youUpdatesTitle,
      backTo: backTo,
      onRefresh: () => _refresh(ref),
      children: [
        Loaded<Updates>(
          value: value,
          onRetry: () => ref.invalidate(updatesProvider),
          builder: (updates) => updates.items.isEmpty
              ? EmptyBlock(
                  title: l10n.youUpdatesEmpty,
                  message: l10n.youUpdatesEmptyHint,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in updates.items)
                      _row(context, ref, l10n, item),
                    if (updates.moreError case final error?) Problem(error),
                    if (updates.more)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: MilaButton(
                          label: l10n.youOlder,
                          variant: MilaButtonVariant.outline,
                          loading: updates.loadingMore,
                          onPressed: () => unawaited(
                            ref.read(updatesProvider.notifier).loadMore(),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    NotificationItem item,
  ) {
    final when = l10n.youWhen(formatDay(item.at), formatTime(item.at));
    // An update that only says something has nowhere to go.
    final leads = _leadsTo(item) != Paths.updates;
    return MergeSemantics(
      child: MilaRow(
        kicker: item.read ? when : l10n.youNew(when),
        title: item.title,
        subtitle: item.body.isEmpty ? null : item.body,
        onTap: leads ? () => unawaited(_open(context, ref, item)) : null,
      ),
    );
  }
}
