import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The four tabs.
class AppShell extends ConsumerWidget {
  const new({required this.shell, required this.location, super.key});

  final StatefulNavigationShell shell;
  final String location;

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
      child: _WithCheckin(
        // Not above the screen it leads to.
        due: location.endsWith('/today') ? null : badges.checkin,
        child: shell,
      ),
    );
  }
}

/// A due check-in, above whatever the member opened the app for.
class _WithCheckin extends ConsumerStatefulWidget {
  const new({required this.due, required this.child});

  final CheckinDue? due;
  final Widget child;

  @override
  ConsumerState<_WithCheckin> createState() => _WithCheckinState();
}

class _WithCheckinState extends ConsumerState<_WithCheckin> {
  /// Looks again when the check-in falls due while the app is open.
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final due = widget.due;
    final now = ref.watch(clockProvider)();
    _timer?.cancel();
    if (due != null && now.isBefore(due.from)) {
      _timer = Timer(due.from.difference(now), () {
        if (mounted) setState(() {});
      });
    }
    final shown = due != null && due.at(now);
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    // The same two places either way, so that the page keeps its state.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shown)
          Material(
            color: colors.soft,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: context.screenPadding,
                ),
                child: MilaRow(
                  title: l10n.appCheckinTitle,
                  subtitle: l10n.appCheckinHint,
                  divider: false,
                  onTap: () => context.go(Paths.today(due.dateId)),
                ),
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: shown,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
