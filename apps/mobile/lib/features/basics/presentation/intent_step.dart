import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/labels.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/basics/application/basics.dart';
import 'package:mila/features/basics/presentation/basics_frame.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// What the member is looking for.
class IntentStep extends ConsumerStatefulWidget {
  const new({required this.profile, required this.editing, super.key});

  final OwnProfile profile;
  final bool editing;

  @override
  ConsumerState<IntentStep> createState() => _IntentStepState();
}

class _IntentStepState extends ConsumerState<IntentStep> {
  late RelationshipIntent? _intent = widget.profile.intent;
  bool _busy = false;
  Object? _error;

  Future<void> _save() async {
    final intent = _intent;
    if (intent == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await saveBasics(ref, ProfileChanges()..intent(intent));
      if (mounted) leaveStep(context, step: 4, editing: widget.editing);
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return BasicsFrame(
      step: 4,
      editing: widget.editing,
      title: l10n.basicsIntentTitle,
      primaryLabel: widget.editing ? l10n.basicsSave : l10n.basicsNext,
      onPrimary: _intent == null ? null : () => unawaited(_save()),
      busy: _busy,
      error: _error,
      children: [
        for (final intent in RelationshipIntent.values)
          RadioRow(
            title: intentLabel(intent, l10n),
            selected: _intent == intent,
            onTap: () => setState(() => _intent = intent),
          ),
      ],
    );
  }
}
