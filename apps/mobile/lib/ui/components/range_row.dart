import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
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
    this.ends,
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
       onRangeChanged = null,
       ends = null;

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

  /// The two ends of a span by name, each with buttons that move it by one:
  /// a thumb is hard to place on a long span and has no name of its own.
  final RangeEnds? ends;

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
              // With named ends below, those are what is read.
              ? ExcludeSemantics(
                  excluding: ends != null,
                  child: RangeSlider(
                    values: RangeValues(start!, end!),
                    min: min,
                    max: max,
                    divisions: divisions,
                    semanticFormatterCallback: format,
                    onChanged: onRangeChanged == null
                        ? null
                        : (v) => onRangeChanged!(v.start, v.end),
                  ),
                )
              : MergeSemantics(
                  child: Semantics(
                    label: label,
                    child: Slider(
                      value: value!,
                      min: min,
                      max: max,
                      divisions: divisions,
                      semanticFormatterCallback: format,
                      onChanged: onChanged,
                    ),
                  ),
                ),
        ),
        if (ends case final names?) ...[
          _end(
            context,
            names.start,
            start!,
            lowest: min,
            highest: end!,
            onMove: (v) => onRangeChanged?.call(v, end!),
          ),
          _end(
            context,
            names.end,
            end!,
            lowest: start!,
            highest: max,
            onMove: (v) => onRangeChanged?.call(start!, v),
          ),
        ],
      ],
    );
  }

  /// One end of the span, moved a step at a time.
  Widget _end(
    BuildContext context,
    RangeEnd name,
    double at, {
    required double lowest,
    required double highest,
    required ValueChanged<double> onMove,
  }) {
    final colors = context.colors;
    final type = context.type;
    Widget step(String tooltip, MilaIconData icon, double to) => IconButton(
      tooltip: tooltip,
      onPressed: to < lowest || to > highest || onRangeChanged == null
          ? null
          : () => onMove(to),
      icon: MilaIcon(icon, size: 20, color: colors.ink),
    );
    return Row(
      children: [
        Expanded(
          child: Text(name.label, style: type.body.copyWith(color: colors.ink)),
        ),
        step(name.less, MilaIcons.minus, at - 1),
        SizedBox(
          width: 44,
          child: Semantics(
            liveRegion: true,
            label: '${name.label} ${format(at)}',
            excludeSemantics: true,
            child: Text(
              format(at),
              textAlign: TextAlign.center,
              style: type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
        ),
        step(name.more, MilaIcons.plus, at + 1),
      ],
    );
  }
}

/// What one end of a span is called, and what its two buttons do.
@immutable
class RangeEnd {
  const new({required this.label, required this.less, required this.more});

  final String label;
  final String less;
  final String more;
}

@immutable
class RangeEnds {
  const new(this.start, this.end);

  final RangeEnd start;
  final RangeEnd end;
}
