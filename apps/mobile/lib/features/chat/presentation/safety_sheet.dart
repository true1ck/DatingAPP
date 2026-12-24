/// Reachable from the top of every chat: report, block, date-day safety.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/domain/safety.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// [dateIsOn] when there is a booked date to stay safe on.
Future<void> showChatSafety(
  BuildContext context, {
  required String dateId,
  required String conversationId,
  required String otherId,
  required String? otherName,
  required bool dateIsOn,
}) {
  final l10n = AppLocalizations.of(context);
  // The chat's own navigation, which outlives the sheet.
  final router = GoRouter.of(context);
  return showMilaSheet<void>(
    context,
    closeLabel: l10n.coreClose,
    builder: (sheet) {
      void leave(VoidCallback then) {
        Navigator.of(sheet).pop();
        then();
      }

      return MilaSheet(
        title: l10n.chatSafetyTitle,
        secondaryAction: MilaButton(
          label: l10n.chatSafetyClose,
          variant: MilaButtonVariant.text,
          onPressed: () => Navigator.of(sheet).pop(),
        ),
        child: MilaRowGroup(
          children: [
            MilaRow(
              title: otherName == null
                  ? l10n.chatReportPerson
                  : l10n.chatReport(otherName),
              subtitle: l10n.chatReportHint,
              onTap: () => leave(
                () => unawaited(
                  router.push(
                    Paths.report(
                      context: ContextType.chat,
                      contextId: conversationId,
                      userId: otherId,
                    ),
                    extra: otherName,
                  ),
                ),
              ),
            ),
            if (dateIsOn)
              MilaRow(
                title: l10n.chatDaySafety,
                subtitle: l10n.chatDaySafetyHint,
                onTap: () => leave(() => router.go(Paths.today(dateId))),
              ),
            MilaRow(
              title: l10n.chatSeeDate,
              onTap: () => leave(() => router.go(Paths.date(dateId))),
            ),
          ],
        ),
      );
    },
  );
}
