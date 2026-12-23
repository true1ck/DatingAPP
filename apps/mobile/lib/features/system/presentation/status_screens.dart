/// Offline on a first start, maintenance, and "update the app".
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/features/system/presentation/system_page.dart';
import 'package:mila/l10n/app_localizations.dart';

class OfflineScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return SystemPage(
      title: l10n.systemOfflineTitle,
      children: [
        Text(l10n.systemOfflineBody, textAlign: TextAlign.center),
        FilledButton(
          onPressed: () => ref.invalidate(configProvider),
          child: Text(l10n.coreRetry),
        ),
      ],
    );
  }
}

class MaintenanceScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final message = ref.watch(configProvider).value?.maintenanceMessage;
    return SystemPage(
      title: l10n.systemMaintenanceTitle,
      children: [
        Text(
          message ?? l10n.systemMaintenanceBody,
          textAlign: TextAlign.center,
        ),
        FilledButton(
          onPressed: () async {
            // Also tries again a call the server did not know.
            ref.invalidate(serverOutdatedProvider);
            await ref.read(configProvider.notifier).refresh();
          },
          child: Text(l10n.coreRetry),
        ),
      ],
    );
  }
}

class UpdateScreen extends ConsumerWidget {
  const new({super.key});

  /// Where the new version is: the store, else the website's download page.
  static Uri? _source(PublicConfig? config) {
    if (kIsWeb) return Uri.base;
    if (config == null) return null;
    final store = defaultTargetPlatform == TargetPlatform.iOS
        ? config.storeUrlIos
        : config.storeUrlAndroid;
    if (store != null) return Uri.tryParse(store);
    if (config.siteUrl.isEmpty) return null;
    return Uri.tryParse('${config.siteUrl}/download');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final source = _source(ref.watch(configProvider).value);
    return SystemPage(
      title: l10n.systemUpdateTitle,
      children: [
        Text(l10n.systemUpdateBody, textAlign: TextAlign.center),
        if (source != null)
          FilledButton(
            onPressed: () => ref.read(hostedPageProvider).open(source),
            child: Text(kIsWeb ? l10n.systemReload : l10n.systemUpdateButton),
          ),
      ],
    );
  }
}
