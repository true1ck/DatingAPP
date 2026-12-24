import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/lifecycle.dart';
import 'package:mila/app/router.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/platform/popups.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/components/banner.dart';
import 'package:mila/ui/components/focus_ring.dart';
import 'package:mila/ui/components/tap_guard.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';

class MilaApp extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<MilaApp> createState() => _MilaAppState();
}

class _MilaAppState extends ConsumerState<MilaApp> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
    theme: milaTheme(Brightness.light),
    darkTheme: milaTheme(Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    scaffoldMessengerKey: _messengerKey,
    routerConfig: ref.watch(routerConfigProvider),
    builder: (context, child) => AppLifecycle(
      messengerKey: _messengerKey,
      child: TapGuard(
        changed: Popups.current!.changed,
        presses: listenForPresses,
        child: FocusRing(
          child: OfflineBanner(child: child ?? const SizedBox.shrink()),
        ),
      ),
    ),
  );
}

/// A thin line above everything while the server can't be reached.
class OfflineBanner extends ConsumerWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(connectivityProvider);
    // The first-start screen says it itself: nothing was loaded to be showing.
    final quiet = online || ref.watch(appGateProvider) == AppGate.offline;
    // Always two children, so the screens keep their state when it changes.
    return Column(
      children: [
        if (quiet)
          const SizedBox.shrink()
        else
          Material(
            color: context.colors.paper,
            child: SafeArea(
              bottom: false,
              child: MilaNotice(
                message: AppLocalizations.of(context).coreOffline,
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: !quiet,
            child: child,
          ),
        ),
      ],
    );
  }
}

/// A developer started the app without build settings.
class UnconfiguredApp extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: milaTheme(Brightness.light),
    darkTheme: milaTheme(Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                AppLocalizations.of(context).appNotConfigured,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
