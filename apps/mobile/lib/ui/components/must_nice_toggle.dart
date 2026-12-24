import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/text_options.dart';

enum PreferenceWeight {
  /// Rules people out.
  must,

  /// Only nudges the ranking.
  nice,

  /// Does not matter.
  any,
}

/// "Must / Nice", with "Doesn't matter" when [anyLabel] is given.
class MustNiceToggle extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    required this.mustLabel,
    required this.niceLabel,
    this.anyLabel,
    this.label,
    super.key,
  });

  /// What is being weighed, read as the name of the three choices.
  final String? label;

  final PreferenceWeight value;
  final ValueChanged<PreferenceWeight>? onChanged;
  final String mustLabel;
  final String niceLabel;
  final String? anyLabel;

  @override
  Widget build(BuildContext context) {
    final options = [mustLabel, niceLabel, ?anyLabel];
    final index = value.index;
    final change = onChanged;
    return TextOptions(
      label: label,
      options: options,
      selected: index < options.length ? index : null,
      onSelected: change == null
          ? null
          : (i) => change(PreferenceWeight.values[i]),
      spacing: 4,
      fontSize: 13.5,
      padding: 8,
    );
  }
}
