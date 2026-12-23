import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/labels.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/basics/application/basics.dart';
import 'package:mila/features/basics/presentation/basics_frame.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Who to be introduced to.
class InterestStep extends ConsumerStatefulWidget {
  const new({required this.profile, required this.editing, super.key});

  final OwnProfile profile;
  final bool editing;

  @override
  ConsumerState<InterestStep> createState() => _InterestStepState();
}

class _InterestStepState extends ConsumerState<InterestStep> {
  late final Set<Gender> _chosen = {...widget.profile.interestedIn};
  bool _busy = false;
  Object? _error;

  Future<void> _save() async {
    if (_chosen.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await saveBasics(
        ref,
        ProfileChanges()..interestedIn([
          for (final gender in Gender.values)
            if (_chosen.contains(gender)) gender,
        ]),
      );
      if (mounted) leaveStep(context, step: 2, editing: widget.editing);
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final sameOpen = ref
        .watch(sameGenderProvider(widget.profile.cityCode))
        .value;
    final own = widget.profile.gender;
    // Said, not hidden: the choice is kept either way.
    final note = switch (sameOpen) {
      false when _chosen.length == 1 && _chosen.first == own =>
        l10n.basicsOnlySameGender,
      false => l10n.basicsSameGenderClosed,
      _ => null,
    };
    return BasicsFrame(
      step: 2,
      editing: widget.editing,
      title: l10n.basicsInterestTitle,
      subtitle: l10n.basicsInterestHelp,
      primaryLabel: widget.editing ? l10n.basicsSave : l10n.basicsNext,
      onPrimary: _chosen.isEmpty ? null : () => unawaited(_save()),
      busy: _busy,
      error: _error,
      children: [
        for (final gender in Gender.values)
          CheckRow(
            title: genderPluralLabel(gender, l10n),
            checked: _chosen.contains(gender),
            divider: true,
            onChanged: (checked) => setState(() {
              checked ? _chosen.add(gender) : _chosen.remove(gender);
              _error = null;
            }),
          ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(
              liveRegion: true,
              child: Text(note, style: type.small.copyWith(color: colors.ink2)),
            ),
          ),
      ],
    );
  }
}
