/// Stand-ins for the routes whose screens a feature has not built yet. Each
/// feature replaces its own; this file goes when none are left.
library;

import 'package:material_ui/material_ui.dart';
import 'package:mila/l10n/app_localizations.dart';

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
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title(l10n), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(l10n.coreBeingBuilt),
          ],
        ),
      ),
    );
  }
}

/// A route shown as a bottom sheet over its parent, so it can be linked to and
/// Android back closes only the sheet.
class SheetRoutePage<T> extends Page<T> {
  const new({required this.child, super.key, super.name});

  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => ModalBottomSheetRoute<T>(
    settings: this,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => child,
  );
}
