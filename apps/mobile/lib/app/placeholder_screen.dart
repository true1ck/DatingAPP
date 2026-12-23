import 'package:material_ui/material_ui.dart';
import 'package:mila/l10n/app_localizations.dart';

class PlaceholderScreen extends StatelessWidget {
  const new({required this.configured, super.key});

  final bool configured;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.appTitle, style: text.headlineMedium),
                const SizedBox(height: 12),
                Text(
                  configured
                      ? l10n.placeholderMessage
                      : l10n.notConfiguredMessage,
                  textAlign: TextAlign.center,
                  style: text.bodyLarge,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
