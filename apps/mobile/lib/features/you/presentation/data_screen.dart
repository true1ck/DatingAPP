/// A copy of one's data, for someone who has no You tab: still joining, or
/// asked to agree to the notice again.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/app/links.dart';
import 'package:mila/features/you/application/you.dart';
import 'package:mila/features/you/presentation/export_section.dart';
import 'package:mila/features/you/presentation/you_page.dart';
import 'package:mila/l10n/app_localizations.dart';

class DataScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => YouPage(
    title: AppLocalizations.of(context).youData,
    backTo: Paths.root,
    onRefresh: () async => ref.invalidate(exportProvider),
    children: const [ExportSection()],
  );
}
