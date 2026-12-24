import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/labels.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/features/basics/application/basics.dart';
import 'package:mila/features/basics/presentation/basics_frame.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _maxName = 30;

/// Letters of any script, with the spaces, full stops, hyphens and apostrophes
/// names have. The server refuses digits, emoji and symbols too.
final _letters = RegExp(r"^[\p{L}\p{M}\u200C\u200D .'’\-]+$", unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);

/// First name and gender.
class NameStep extends ConsumerStatefulWidget {
  const new({required this.profile, required this.editing, super.key});

  final OwnProfile profile;
  final bool editing;

  @override
  ConsumerState<NameStep> createState() => _NameStepState();
}

class _NameStepState extends ConsumerState<NameStep> {
  late final _name = TextEditingController(text: widget.profile.firstName);
  late Gender? _gender = widget.profile.gender;
  bool _busy = false;
  Object? _error;

  /// The server keeps the name after approval, and the gender once the profile
  /// has been sent for review: until then a mistake can be put right here.
  bool get _genderLocked =>
      widget.profile.gender != null &&
      widget.profile.onboardingState != OnboardingState.idVerified &&
      widget.profile.onboardingState != OnboardingState.interviewDone;
  bool get _nameSet => widget.profile.onboardingState.isMember;

  String get _trimmed => _name.text.trim();

  /// Judged only while it can still be changed.
  bool get _notAName =>
      !_nameSet &&
      _trimmed.isNotEmpty &&
      !(_letters.hasMatch(_trimmed) && _letter.hasMatch(_trimmed));

  bool get _ready =>
      _trimmed.isNotEmpty &&
      !_notAName &&
      _trimmed.characters.length <= _maxName &&
      _gender != null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final gender = _gender;
    if (!_ready || gender == null || _busy) return;
    final l10n = AppLocalizations.of(context);
    final changed = gender != widget.profile.gender;
    if (changed) {
      final sure = await confirmForever(
        context,
        title: l10n.basicsConfirmGender(genderLabel(gender, l10n)),
        body: l10n.basicsConfirmGenderBody,
      );
      if (!sure || !mounted) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final changes = ProfileChanges();
    if (!_nameSet) changes.firstName(_trimmed);
    if (changed) changes.gender(gender);
    try {
      await saveBasics(ref, changes);
      if (mounted) leaveStep(context, step: 1, editing: widget.editing);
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
    return BasicsFrame(
      step: 1,
      editing: widget.editing,
      title: l10n.basicsNameTitle,
      primaryLabel: widget.editing ? l10n.basicsSave : l10n.basicsNext,
      onPrimary: _ready ? () => unawaited(_save()) : null,
      busy: _busy,
      error: _error,
      children: [
        MilaField(
          controller: _name,
          label: l10n.basicsFirstName,
          enabled: !_nameSet,
          maxLength: _maxName,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.givenName],
          helperText: _nameSet ? l10n.basicsNameLocked : l10n.basicsNameHelp,
          errorText: _notAName
              ? l10n.basicsNameLetters
              : _trimmed.characters.length > _maxName
              ? l10n.basicsNameTooLong
              : null,
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 24),
        Text(l10n.basicsGender, style: type.label.copyWith(color: colors.ink2)),
        // Once locked it is shown, not offered: radios that ignore a tap read as
        // broken.
        if (widget.profile.gender case final kept? when _genderLocked)
          MergeSemantics(
            child: MilaRow(
              title: genderLabel(kept, l10n),
              subtitle: l10n.basicsGenderLocked,
              trailing: MilaIcon(MilaIcons.lock, size: 20, color: colors.ink2),
              chevron: false,
              stackTrailing: false,
            ),
          )
        else
          for (final gender in Gender.values)
            RadioRow(
              title: genderLabel(gender, l10n),
              selected: _gender == gender,
              onTap: () => setState(() => _gender = gender),
            ),
        // What only Mila can change has the way to ask beside it.
        if (_nameSet || _genderLocked)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MilaButton(
              label: l10n.youContactTitle,
              variant: MilaButtonVariant.text,
              expand: false,
              onPressed: () => unawaited(
                context.push(
                  widget.profile.onboardingState.isMember
                      ? Paths.contact
                      : Paths.earlyContact,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
