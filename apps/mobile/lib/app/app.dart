import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/theme.dart';

class MilaApp extends StatelessWidget {
  const new({required this.router, super.key});

  final GoRouter router;

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
    theme: milaTheme(Brightness.light),
    darkTheme: milaTheme(Brightness.dark),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    routerConfig: router,
  );
}
