/// Asking once before a place is let go: someone else may take it.
library;

import 'package:flutter/widgets.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

Future<bool> confirmGiveUp(BuildContext context) async {
  final sure = await showMilaSheet<bool>(
    context,
    closeLabel: AppLocalizations.of(context).coreClose,
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      return MilaSheet(
        title: l10n.eventsGiveUpTitle,
        primaryAction: MilaButton(
          label: l10n.eventsGiveUp,
          variant: MilaButtonVariant.destructive,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        secondaryAction: MilaButton(
          label: l10n.eventsKeep,
          variant: MilaButtonVariant.text,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        child: Text(
          l10n.eventsGiveUpMessage,
          style: context.type.body.copyWith(color: context.colors.ink),
        ),
      );
    },
  );
  return sure ?? false;
}
