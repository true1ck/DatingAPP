import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/adaptive/nav_scaffold.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/tab_bar.dart';

/// The four tabs.
class AppShell extends ConsumerWidget {
  const new({required this.shell, super.key});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final badges = ref.watch(badgesProvider);
    String? unread(int count) => count > 0 ? l10n.appTabUnread(count) : null;
    return MilaNavScaffold(
      tabs: [
        MilaTab(icon: MilaIcons.intros, label: l10n.appTabIntros),
        MilaTab(
          icon: MilaIcons.dates,
          label: l10n.appTabDates,
          badgeLabel: unread(badges.dates),
        ),
        MilaTab(icon: MilaIcons.events, label: l10n.appTabEvents),
        MilaTab(
          icon: MilaIcons.you,
          label: l10n.appTabYou,
          badgeLabel: unread(badges.updates),
        ),
      ],
      currentIndex: shell.currentIndex,
      // A second tap on the current tab goes back to its first screen.
      onTap: (index) =>
          shell.goBranch(index, initialLocation: index == shell.currentIndex),
      child: shell,
    );
  }
}
