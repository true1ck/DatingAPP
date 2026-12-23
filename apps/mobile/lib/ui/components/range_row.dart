import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/context.dart';

/// A number or a span of numbers to drag, with what it means written out.
class RangeRow extends StatelessWidget {
  /// Two thumbs, for example an age span.
  const new({
    required this.label,
    required this.valueText,
    required this.min,
    required this.max,
    required double this.start,
    required double this.end,
    required this.onRangeChanged,
    required this.format,
    this.divisions,
    super.key,
  }) : value = null,
       onChanged = null;

  /// One thumb, for example travel time.
  const new single({
    required this.label,
    required this.valueText,
    required this.min,
    required this.max,
    required double this.value,
    required this.onChanged,
    required this.format,
    this.divisions,
    super.key,
  }) : start = null,
       end = null,
       onRangeChanged = null;

  final String label;

  /// The current choice in words, for example "26 to 33".
  final String valueText;
  final double min;
  final double max;
  final double? start;
  final double? end;
  final double? value;
  final int? divisions;
  final void Function(double start, double end)? onRangeChanged;
  final ValueChanged<double>? onChanged;

  /// Turns a thumb position into the words read aloud.
  final String Function(double value) format;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: type.small.copyWith(color: colors.ink2)),
              Text(valueText, style: type.title.copyWith(color: colors.ink)),
            ],
          ),
        ),
        const SizedBox(height: 4),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            // The thumbs, not the padding, line up with the text.
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: value == null
              ? RangeSlider(
                  values: RangeValues(start!, end!),
                  min: min,
                  max: max,
                  divisions: divisions,
                  semanticFormatterCallback: format,
                  onChanged: onRangeChanged == null
                      ? null
                      : (v) => onRangeChanged!(v.start, v.end),
                )
              : Slider(
                  value: value!,
                  min: min,
                  max: max,
                  divisions: divisions,
                  semanticFormatterCallback: format,
                  onChanged: onChanged,
                ),
        ),
      ],
    );
  }
}
