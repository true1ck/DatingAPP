/// Stand-ins for the routes whose screens a feature has not built yet. Each
/// feature replaces its own; this file goes when none are left.
library;

import 'package:material_ui/material_ui.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/components/sheet.dart';

class PlaceholderScreen extends StatelessWidget {
  const new({required this.title, super.key});

  final String Function(AppLocalizations l10n) title;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title(l10n))),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l10n.coreBeingBuilt, textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }
}

class PlaceholderSheet extends StatelessWidget {
  const new({required this.title, super.key});

  final String Function(AppLocalizations l10n) title;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MilaSheet(title: title(l10n), child: Text(l10n.coreBeingBuilt));
  }
}
