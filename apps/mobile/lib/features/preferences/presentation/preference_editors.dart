import 'package:material_ui/material_ui.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/options.dart';
import 'package:mila/features/preferences/presentation/preference_text.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The longest list the server takes for religion and languages.
const _maxChoices = 20;

/// Opens the editor for [attribute] and returns the value picked, or null.
Future<PreferenceValue?> editValue(
  BuildContext context, {
  required PreferenceAttribute attribute,
  required PreferenceValue? value,
  required RangeValue ages,
}) => showMilaSheet<PreferenceValue>(
  context,
  closeLabel: AppLocalizations.of(context).coreClose,
  builder: (context) => switch (attribute) {
    PreferenceAttribute.age => _RangeEditor(
      attribute: attribute,
      lowest: 21,
      highest: 99,
      initial: value is RangeValue ? value : ages,
    ),
    PreferenceAttribute.height => _RangeEditor(
      attribute: attribute,
      lowest: 120,
      highest: 230,
      initial: value is RangeValue ? value : const RangeValue(150, 190),
    ),
    PreferenceAttribute.travelMinutes => _TravelEditor(
      initial: value is MaxValue ? value.max : 45,
    ),
    PreferenceAttribute.children => _ChildrenEditor(
      initial: value is ChildrenValue ? value : const ChildrenValue(),
    ),
    PreferenceAttribute.languages => _ListPicker(
      attribute: attribute,
      values: languageOptions,
      initial: value is AnyOfValue ? value.anyOf : const [],
    ),
    PreferenceAttribute.religion => _ListPicker(
      attribute: attribute,
      values: religionOptions,
      initial: value is AnyOfValue ? value.anyOf : const [],
    ),
    _ => _ChecksEditor(
      attribute: attribute,
      values: switch (attribute) {
        PreferenceAttribute.intent => [
          for (final v in RelationshipIntent.values) v.wire,
        ],
        PreferenceAttribute.diet => [for (final v in Diet.values) v.wire],
        _ => [for (final v in Frequency.values) v.wire],
      },
      initial: value is AnyOfValue ? value.anyOf : const [],
    ),
  },
);

class _Sheet extends StatelessWidget {
  const new({
    required this.attribute,
    required this.value,
    required this.child,
  });

  final PreferenceAttribute attribute;

  /// Null while nothing valid is picked.
  final PreferenceValue? value;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MilaSheet(
      title: attributeLabel(attribute, l10n),
      primaryAction: MilaButton(
        label: l10n.preferencesDone,
        onPressed: value == null
            ? null
            : () => Navigator.of(context).pop(value),
      ),
      child: child,
    );
  }
}

class _RangeEditor extends StatefulWidget {
  const new({
    required this.attribute,
    required this.lowest,
    required this.highest,
    required this.initial,
  });

  final PreferenceAttribute attribute;
  final int lowest;
  final int highest;
  final RangeValue initial;

  @override
  State<_RangeEditor> createState() => _RangeEditorState();
}

class _RangeEditorState extends State<_RangeEditor> {
  late int _min = widget.initial.min.clamp(widget.lowest, widget.highest);
  late int _max = widget.initial.max.clamp(widget.lowest, widget.highest);

  static RangeEnd _end(AppLocalizations l10n, String label) => RangeEnd(
    label: label,
    less: l10n.preferencesOneLess(label),
    more: l10n.preferencesOneMore(label),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = RangeValue(_min, _max);
    final height = widget.attribute == PreferenceAttribute.height;
    return _Sheet(
      attribute: widget.attribute,
      value: value,
      child: RangeRow(
        label: attributeLabel(widget.attribute, l10n),
        ends: RangeEnds(
          _end(
            l10n,
            height ? l10n.preferencesShortest : l10n.preferencesYoungest,
          ),
          _end(l10n, height ? l10n.preferencesTallest : l10n.preferencesOldest),
        ),
        valueText: height
            ? l10n.preferencesHeightRange(_min, _max)
            : l10n.preferencesAgeRange(_min, _max),
        min: widget.lowest.toDouble(),
        max: widget.highest.toDouble(),
        divisions: widget.highest - widget.lowest,
        start: _min.toDouble(),
        end: _max.toDouble(),
        format: (v) => '${v.round()}',
        onRangeChanged: (start, end) => setState(() {
          _min = start.round();
          _max = end.round();
        }),
      ),
    );
  }
}

class _TravelEditor extends StatefulWidget {
  const new({required this.initial});

  final int initial;

  @override
  State<_TravelEditor> createState() => _TravelEditorState();
}

class _TravelEditorState extends State<_TravelEditor> {
  late int _max = widget.initial.clamp(10, 180);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _Sheet(
      attribute: PreferenceAttribute.travelMinutes,
      value: MaxValue(_max),
      child: RangeRow.single(
        label: l10n.preferencesTravelLabel,
        valueText: l10n.preferencesTravelUpTo(_max),
        min: 10,
        max: 180,
        divisions: 34,
        value: _max.toDouble(),
        format: (v) => l10n.preferencesTravelUpTo(v.round()),
        onChanged: (v) => setState(() => _max = v.round()),
      ),
    );
  }
}

class _ChecksEditor extends StatefulWidget {
  const new({
    required this.attribute,
    required this.values,
    required this.initial,
  });

  final PreferenceAttribute attribute;
  final List<String> values;
  final List<String> initial;

  @override
  State<_ChecksEditor> createState() => _ChecksEditorState();
}

class _ChecksEditorState extends State<_ChecksEditor> {
  late final Set<String> _chosen = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final picked = [
      for (final value in widget.values)
        if (_chosen.contains(value)) value,
    ];
    return _Sheet(
      attribute: widget.attribute,
      value: picked.isEmpty ? null : AnyOfValue(picked),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final value in widget.values)
            CheckRow(
              title: choiceLabel(widget.attribute, value, l10n),
              checked: _chosen.contains(value),
              divider: true,
              onChanged: (checked) => setState(() {
                checked ? _chosen.add(value) : _chosen.remove(value);
              }),
            ),
        ],
      ),
    );
  }
}

class _ChildrenEditor extends StatefulWidget {
  const new({required this.initial});

  final ChildrenValue initial;

  @override
  State<_ChildrenEditor> createState() => _ChildrenEditorState();
}

class _ChildrenEditorState extends State<_ChildrenEditor> {
  late bool? _has = widget.initial.hasChildren;
  late final Set<String> _wants = {...?widget.initial.anyOf};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = context.type.label.copyWith(color: context.colors.ink2);
    final wants = [
      for (final value in WantsChildren.values)
        if (_wants.contains(value.wire)) value.wire,
    ];
    return _Sheet(
      attribute: PreferenceAttribute.children,
      value: _has == null && wants.isEmpty
          ? null
          : ChildrenValue(
              hasChildren: _has,
              anyOf: wants.isEmpty ? null : wants,
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.preferencesTheirChildren, style: label),
          for (final (value, title) in [
            (null, l10n.preferencesEither),
            (false, l10n.preferencesNoChildren),
            (true, l10n.preferencesHasChildren),
          ])
            RadioRow(
              title: title,
              selected: _has == value,
              onTap: () => setState(() => _has = value),
            ),
          const SizedBox(height: 16),
          Text(l10n.preferencesTheyWant, style: label),
          for (final value in WantsChildren.values)
            CheckRow(
              title: choiceLabel(
                PreferenceAttribute.children,
                value.wire,
                l10n,
              ),
              checked: _wants.contains(value.wire),
              divider: true,
              onChanged: (checked) => setState(() {
                checked ? _wants.add(value.wire) : _wants.remove(value.wire);
              }),
            ),
        ],
      ),
    );
  }
}

class _ListPicker extends StatelessWidget {
  const new({
    required this.attribute,
    required this.values,
    required this.initial,
  });

  final PreferenceAttribute attribute;
  final List<String> values;
  final List<String> initial;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PickerSheet(
      title: attributeLabel(attribute, l10n),
      options: [
        for (final value in values) PickerOption(value: value, label: value),
      ],
      selected: {...initial},
      multiple: true,
      doneLabel: l10n.preferencesDone,
      searchLabel: l10n.preferencesSearch,
      emptyLabel: l10n.preferencesNoMatch,
      onDone: (chosen) => Navigator.of(
        context,
      ).pop(chosen.isEmpty ? null : AnyOfValue([...chosen.take(_maxChoices)])),
    );
  }
}
