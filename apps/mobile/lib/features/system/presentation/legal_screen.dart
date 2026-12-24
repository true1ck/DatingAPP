import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/features/system/presentation/system_page.dart';
import 'package:mila/l10n/app_localizations.dart';

/// Points at the published text on the website; the app keeps no copy of its
/// own that could fall behind.
class LegalScreen extends ConsumerWidget {
  const new({required this.document, super.key});

  /// `privacy`, `terms`, `community`, `refunds` or `licences`.
  final String document;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final site = ref.watch(configProvider).value?.siteUrl ?? '';
    final (title, page) = switch (document) {
      'terms' => (l10n.systemLegalTerms, 'terms'),
      'community' => (l10n.systemLegalCommunity, 'community-rules'),
      'refunds' => (l10n.systemLegalRefunds, 'refunds'),
      'licences' => (l10n.systemLegalLicences, null),
      _ => (l10n.systemLegalPrivacy, 'privacy'),
    };
    final uri = page == null || site.isEmpty
        ? null
        : Uri.tryParse('$site/$page');
    return Scaffold(
      // Opened by address, there is nothing to go back to.
      appBar: AppBar(
        leading: context.canPop()
            ? null
            : BackButton(onPressed: () => context.go(Paths.root)),
      ),
      body: SystemPage(
        title: title,
        children: [
          if (page == null)
            FilledButton(
              onPressed: () => showLicensePage(
                context: context,
                applicationName: l10n.appTitle,
              ),
              child: Text(l10n.systemLegalShowLicences),
            )
          else ...[
            Text(l10n.systemLegalOnWeb, textAlign: TextAlign.center),
            if (uri != null)
              FilledButton(
                onPressed: () =>
                    ref.read(hostedPageProvider).open(uri, beside: true),
                child: Text(l10n.systemLegalOpen),
              ),
          ],
        ],
      ),
    );
  }
}
