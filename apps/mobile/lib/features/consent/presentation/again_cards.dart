import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Why someone is being asked again: what the notice says now that it didn't,
/// and what waits for their answer.
class ChangesCard extends StatelessWidget {
  const new({required this.changes, required this.held, super.key});

  /// The server's sentences; none if they couldn't be read.
  final List<String> changes;

  /// Whether introductions are being held back until they agree.
  final bool held;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final body = type.body.copyWith(color: colors.ink);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.consentChangedTitle,
              style: type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
          for (final line
              in changes.isEmpty ? [l10n.consentChangedUnread] : changes)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(line, style: body),
            ),
          if (held)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                l10n.consentChangedHeld,
                style: type.body.copyWith(color: colors.ink2),
              ),
            ),
        ],
      ),
    );
  }
}

/// Saying no is not the only way to leave a notice unagreed: a copy of the data
/// and deleting the account are open without it.
class WithoutAgreeing extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    Widget link(String label, String path) => MilaButton(
      label: label,
      variant: MilaButtonVariant.text,
      expand: false,
      onPressed: () => unawaited(context.push(path)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.consentNotAgreeing,
            style: context.type.body.copyWith(color: context.colors.ink2),
          ),
          Wrap(
            spacing: 24,
            children: [
              link(l10n.consentDownload, Paths.earlyData),
              link(l10n.consentDelete, Paths.earlyDelete),
            ],
          ),
        ],
      ),
    );
  }
}
