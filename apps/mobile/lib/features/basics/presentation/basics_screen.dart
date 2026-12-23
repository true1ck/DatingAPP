import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/features/basics/application/basics.dart';
import 'package:mila/features/basics/presentation/about_step.dart';
import 'package:mila/features/basics/presentation/area_step.dart';
import 'package:mila/features/basics/presentation/basics_frame.dart';
import 'package:mila/features/basics/presentation/intent_step.dart';
import 'package:mila/features/basics/presentation/interest_step.dart';
import 'package:mila/features/basics/presentation/name_step.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// One of the basics screens, started from the member's own row.
class BasicsScreen extends ConsumerWidget {
  const new({required this.step, this.editing = false, super.key});

  final int step;
  final bool editing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final profile = ref.watch(ownProfileProvider);
    final me = profile.value;
    if (me == null) {
      return MilaScaffold(
        // From "Edit profile" there is a way out while it loads or fails.
        onBack: editing
            ? () => context.canPop() ? context.pop() : context.go(Paths.edit)
            : null,
        backLabel: l10n.basicsBack,
        body: profile.hasError
            ? ErrorBlock(
                message: errorText(profile.error!, l10n),
                retryLabel: l10n.coreRetry,
                onRetry: () => ref.invalidate(ownProfileProvider),
              )
            : Padding(
                padding: const EdgeInsets.only(top: 24),
                child: SkeletonRows(semanticLabel: l10n.basicsLoading),
              ),
      );
    }
    final key = ValueKey('basics $step');
    return switch (step.clamp(1, basicsSteps)) {
      1 => NameStep(key: key, profile: me, editing: editing),
      2 => InterestStep(key: key, profile: me, editing: editing),
      3 => AreaStep(key: key, profile: me, editing: editing),
      4 => IntentStep(key: key, profile: me, editing: editing),
      _ => AboutStep(key: key, profile: me, editing: editing),
    };
  }
}
