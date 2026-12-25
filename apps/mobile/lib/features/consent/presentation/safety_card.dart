import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/notifications.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// For a member asked to agree again, above the notice: none of it waits for
/// their answer.
class SafetyCard extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final number = ref.watch(configProvider).value?.emergencyNumber ?? '112';
    final next = ref.watch(badgesProvider.select((badges) => badges.checkin));
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.soft,
          borderRadius: MilaBorders.sheet,
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.consentSafetyTitle,
                style: type.bodyStrong.copyWith(color: colors.ink),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.consentSafetyBody,
                style: type.body.copyWith(color: colors.ink2),
              ),
              const SizedBox(height: 12),
              if (next != null) ...[
                MilaButton(
                  label: l10n.consentSafetyNext,
                  onPressed: () =>
                      unawaited(context.push(Paths.safetyDate(next.dateId))),
                ),
                const SizedBox(height: 8),
              ],
              MilaButton(
                label: l10n.consentSafetyOpen,
                variant: MilaButtonVariant.outline,
                onPressed: () => unawaited(context.push(Paths.safety)),
              ),
              const SizedBox(height: 8),
              MilaButton(
                label: l10n.youCallNumber(number),
                icon: MilaIcons.phone,
                variant: MilaButtonVariant.accent,
                onPressed: () =>
                    unawaited(ref.read(diallerProvider).call(number)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
