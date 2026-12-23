import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/lifecycle.dart';
import 'package:mila/app/router.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/theme.dart';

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
    routerConfig: ref.watch(routerProvider),
    builder: (context, child) => AppLifecycle(
      messengerKey: _messengerKey,
      child: OfflineBanner(child: child ?? const SizedBox.shrink()),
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
    final theme = Theme.of(context);
    // Always two children, so the screens keep their state when it changes.
    return Column(
      children: [
        if (online)
          const SizedBox.shrink()
        else
          Material(
            color: theme.colorScheme.surfaceContainerHighest,
            child: SafeArea(
              bottom: false,
              child: Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(
                      AppLocalizations.of(context).coreOffline,
                      style: theme.textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: !online,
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
