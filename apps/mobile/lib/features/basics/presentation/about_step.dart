import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/labels.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/options.dart';
import 'package:mila/features/basics/application/basics.dart';
import 'package:mila/features/basics/presentation/basics_frame.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const _minHeight = 120;
const _maxHeight = 230;

/// Where the list of heights opens before one is chosen.
const _commonHeight = 165;

/// Everything here may be left empty.
class AboutStep extends ConsumerStatefulWidget {
  const new({required this.profile, required this.editing, super.key});

  final OwnProfile profile;
  final bool editing;

  @override
  ConsumerState<AboutStep> createState() => _AboutStepState();
}

class _AboutStepState extends ConsumerState<AboutStep> {
  late int? _height = widget.profile.heightCm;
  late Diet? _diet = widget.profile.diet;
  late Frequency? _smoking = widget.profile.smoking;
  late Frequency? _drinking = widget.profile.drinking;
  late bool? _hasChildren = widget.profile.hasChildren;
  late WantsChildren? _wants = widget.profile.wantsChildren;
  late final Set<String> _languages = {...widget.profile.languages};
  late String? _religion = widget.profile.religion;
  late final _job = TextEditingController(text: widget.profile.jobTitle);
  late final _company = TextEditingController(text: widget.profile.company);
  late final _education = TextEditingController(text: widget.profile.education);
  bool _busy = false;
  Object? _error;

  /// The written field a refusal is about, when it can be told.
  TextEditingController? _refused;
  String? _refusal;
  final Map<TextEditingController, GlobalKey> _keys = {};

  GlobalKey _keyOf(TextEditingController field) =>
      _keys.putIfAbsent(field, GlobalKey.new);

  void _edited(String _) => setState(() {
    _error = null;
    _refused = null;
  });

  /// The server does not say which field it is refusing, only, at most, the
  /// words it would not take.
  void _refuse(RuleError error) {
    final l10n = AppLocalizations.of(context);
    final words = RegExp('"(.+)"').firstMatch(error.message)?.group(1);
    for (final (field, label) in [
      (_job, l10n.basicsJob),
      (_company, l10n.basicsCompany),
      (_education, l10n.basicsEducation),
    ]) {
      final text = field.text;
      if (words == null ? !_contact.hasMatch(text) : !text.contains(words)) {
        continue;
      }
      _refused = field;
      _refusal = errorText(error, l10n);
      _error = RuleError(error.code, message: l10n.basicsCheckField(label));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = _keys[field]?.currentContext;
        if (at != null) Scrollable.ensureVisible(at, alignment: 0.5);
      });
      return;
    }
    _error = error;
  }

  /// A long number, a handle or a web address.
  static final _contact = RegExp(
    r'(\d[\s().-]*){7,}|@|https?:|www\.|\.(com|in|me)\b',
    caseSensitive: false,
  );

  @override
  void dispose() {
    _job.dispose();
    _company.dispose();
    _education.dispose();
    super.dispose();
  }

  bool get _tooLong =>
      _job.text.trim().characters.length > 60 ||
      _company.text.trim().characters.length > 60 ||
      _education.text.trim().characters.length > 80;

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? text(TextEditingController field) {
      final value = field.text.trim();
      return value.isEmpty ? null : value;
    }

    final changes = ProfileChanges()
      ..heightCm(_height)
      ..diet(_diet)
      ..smoking(_smoking)
      ..drinking(_drinking)
      ..hasChildren(value: _hasChildren)
      ..wantsChildren(_wants)
      ..languages([..._languages])
      ..religion(_religion)
      ..jobTitle(text(_job))
      ..company(text(_company))
      ..education(text(_education));
    try {
      await saveBasics(ref, changes);
      if (mounted) {
        leaveStep(context, step: basicsSteps, editing: widget.editing);
      }
    } on RuleError catch (error) {
      if (mounted) {
        setState(
          () => error.code == 'contains_contact_details'
              ? _refuse(error)
              : _error = error,
        );
      }
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _heightText(int cm) {
    final inches = (cm / 2.54).round();
    return AppLocalizations.of(context)
        .basicsHeightValue(cm, inches ~/ 12, inches % 12);
  }

  /// As people type it: 5'4.
  static String _feet(int cm) {
    final inches = (cm / 2.54).round();
    return "${inches ~/ 12}'${inches % 12}";
  }

  /// Reads "5'4", "5.4", "5 ft 4 in" and "5 feet 4" alike.
  static String _asFeet(String query) => query
      .replaceAll(RegExp(r'\s*(feet|foot|ft|[’′‘.])\s*'), "'")
      .replaceAll(RegExp(r'\s*(inches|inch|in|"|”|″)'), '')
      .replaceAll(' ', '');

  Future<void> _pick({
    required String title,
    required List<PickerOption> options,
    required Set<String> selected,
    required ValueChanged<Set<String>> onChosen,
    bool multiple = false,
    String? startAt,
    String Function(String query)? tidy,
  }) async {
    final l10n = AppLocalizations.of(context);
    await showMilaSheet<void>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) => PickerSheet(
        title: title,
        options: options,
        selected: selected,
        multiple: multiple,
        startAt: startAt,
        tidy: tidy,
        doneLabel: multiple ? l10n.basicsDone : null,
        searchLabel: l10n.basicsSearch,
        emptyLabel: l10n.basicsNoMatch,
        onDone: (chosen) {
          Navigator.of(context).pop();
          if (mounted) setState(() => onChosen(chosen));
        },
      ),
    );
  }

  /// Chips where tapping the chosen one takes the answer back.
  Widget _chips<T>(
    String label,
    List<T> values,
    T? chosen,
    String Function(T value) text,
    ValueChanged<T?> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.type.label.copyWith(color: context.colors.ink2),
        ),
        const SizedBox(height: 6),
        MilaChips(
          children: [
            for (final value in values)
              MilaChip(
                label: text(value),
                exclusive: true,
                selected: value == chosen,
                onSelected: (selected) =>
                    setState(() => onChanged(selected ? value : null)),
              ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final height = _height;
    final shown = widget.editing ? ref.watch(shownBasicsProvider).value : null;
    // Others see the earlier one until a reviewer has looked at the saved one.
    String? waiting(
      TextEditingController field,
      String? saved,
      String? Function(Basics shown) theirs,
    ) =>
        shown != null &&
            saved != null &&
            saved != theirs(shown) &&
            field.text.trim() == saved
        ? l10n.basicsInReview
        : null;
    return BasicsFrame(
      step: basicsSteps,
      editing: widget.editing,
      title: l10n.basicsAboutTitle,
      subtitle: l10n.basicsAboutHelp,
      primaryLabel: widget.editing ? l10n.basicsSave : l10n.basicsSaveContinue,
      onPrimary: _tooLong ? null : () => unawaited(_save()),
      busy: _busy,
      error: _error,
      secondary: widget.editing
          ? null
          : MilaButton(
              label: l10n.basicsSkip,
              variant: MilaButtonVariant.text,
              onPressed: _busy
                  ? null
                  : () => leaveStep(context, step: basicsSteps, editing: false),
            ),
      children: [
        MilaRowGroup(
          children: [
            MilaRow(
              kicker: l10n.basicsHeight,
              title: height == null
                  ? l10n.basicsNotShared
                  : _heightText(height),
              onTap: () => unawaited(
                _pick(
                  title: l10n.basicsHeight,
                  options: [
                    PickerOption(value: '', label: l10n.basicsNotShared),
                    for (var cm = _minHeight; cm <= _maxHeight; cm++)
                      PickerOption(
                        value: '$cm',
                        label: _heightText(cm),
                        alsoFoundBy: [_feet(cm)],
                      ),
                  ],
                  selected: {'${height ?? ''}'},
                  // Not the shortest the server takes, a long way from most.
                  startAt: '${height ?? _commonHeight}',
                  tidy: _asFeet,
                  onChosen: (chosen) =>
                      _height = int.tryParse(chosen.firstOrNull ?? ''),
                ),
              ),
            ),
            MilaRow(
              kicker: l10n.basicsLanguages,
              title: _languages.isEmpty
                  ? l10n.basicsNotShared
                  : _languages.join(', '),
              onTap: () => unawaited(
                _pick(
                  title: l10n.basicsLanguages,
                  multiple: true,
                  options: [
                    for (final name in languageOptions)
                      PickerOption(value: name, label: name),
                  ],
                  selected: {..._languages},
                  onChosen: (chosen) {
                    _languages
                      ..clear()
                      ..addAll(chosen.take(maxLanguages));
                  },
                ),
              ),
            ),
            MilaRow(
              kicker: l10n.basicsReligion,
              title: _religion ?? l10n.basicsNotShared,
              onTap: () => unawaited(
                _pick(
                  title: l10n.basicsReligion,
                  options: [
                    PickerOption(value: '', label: l10n.basicsNotShared),
                    for (final name in religionOptions)
                      PickerOption(value: name, label: name),
                  ],
                  selected: {_religion ?? ''},
                  onChosen: (chosen) {
                    final value = chosen.firstOrNull ?? '';
                    _religion = value.isEmpty ? null : value;
                  },
                ),
              ),
            ),
          ],
        ),
        _chips(
          l10n.basicsDiet,
          Diet.values,
          _diet,
          (value) => dietLabel(value, l10n),
          (value) => _diet = value,
        ),
        _chips(
          l10n.basicsSmoking,
          Frequency.values,
          _smoking,
          (value) => frequencyLabel(value, l10n),
          (value) => _smoking = value,
        ),
        _chips(
          l10n.basicsDrinking,
          Frequency.values,
          _drinking,
          (value) => frequencyLabel(value, l10n),
          (value) => _drinking = value,
        ),
        _chips(
          l10n.basicsHasChildren,
          const [true, false],
          _hasChildren,
          (value) => value ? l10n.basicsYes : l10n.basicsNo,
          (value) => _hasChildren = value,
        ),
        _chips(
          l10n.basicsWantsChildren,
          WantsChildren.values,
          _wants,
          (value) => wantsChildrenLabel(value, l10n),
          (value) => _wants = value,
        ),
        const SizedBox(height: 24),
        MilaField(
          key: _keyOf(_job),
          controller: _job,
          label: l10n.basicsJob,
          errorText: _refused == _job ? _refusal : null,
          helperText: waiting(_job, widget.profile.jobTitle, (b) => b.jobTitle),
          maxLength: 60,
          textInputAction: TextInputAction.next,
          onChanged: _edited,
        ),
        const SizedBox(height: 16),
        MilaField(
          key: _keyOf(_company),
          controller: _company,
          label: l10n.basicsCompany,
          errorText: _refused == _company ? _refusal : null,
          helperText: waiting(
            _company,
            widget.profile.company,
            (b) => b.company,
          ),
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          onChanged: _edited,
        ),
        const SizedBox(height: 16),
        MilaField(
          key: _keyOf(_education),
          controller: _education,
          label: l10n.basicsEducation,
          errorText: _refused == _education ? _refusal : null,
          helperText: waiting(
            _education,
            widget.profile.education,
            (b) => b.education,
          ),
          maxLength: 80,
          textInputAction: TextInputAction.done,
          onChanged: _edited,
        ),
      ],
    );
  }
}
