import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/l10n/app_localizations.dart';

/// The four tabs: a bottom bar on phones, a rail from 600 wide.
class AppShell extends ConsumerWidget {
  const new({required this.shell, super.key});

  static const _railWidth = 600.0;

  final StatefulNavigationShell shell;

  void _select(int index) =>
      // A second tap on the current tab goes back to its first screen.
      shell.goBranch(index, initialLocation: index == shell.currentIndex);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final badges = ref.watch(badgesProvider);
    Widget icon(IconData data, int count) =>
        Badge(isLabelVisible: count > 0, smallSize: 8, child: Icon(data));
    final tabs = [
      (icon(Icons.favorite_border, 0), l10n.appTabIntros),
      (icon(Icons.calendar_today_outlined, badges.dates), l10n.appTabDates),
      (icon(Icons.groups_outlined, 0), l10n.appTabEvents),
      (icon(Icons.person_outline, badges.updates), l10n.appTabYou),
    ];

    if (MediaQuery.sizeOf(context).width >= _railWidth) {
      return Scaffold(
        body: Row(
          children: [
            SafeArea(
              right: false,
              child: NavigationRail(
                scrollable: true,
                labelType: NavigationRailLabelType.all,
                selectedIndex: shell.currentIndex,
                onDestinationSelected: _select,
                destinations: [
                  for (final (icon, label) in tabs)
                    NavigationRailDestination(icon: icon, label: Text(label)),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: shell),
          ],
        ),
      );
    }
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: _select,
        destinations: [
          for (final (icon, label) in tabs)
            NavigationDestination(icon: icon, label: label),
        ],
      ),
    );
  }
}
