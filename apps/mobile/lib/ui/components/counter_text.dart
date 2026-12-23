import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';

/// "176 / 400". Read out once 90 % of the room is used.
class CounterText extends StatelessWidget {
  const new({
    required this.count,
    required this.max,
    this.semanticLabel,
    super.key,
  });

  final int count;
  final int max;

  /// For example "176 of 400 characters".
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: count >= max * 0.9,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: Text(
        '$count / $max',
        style: context.type.label.copyWith(
          color: count > max ? colors.danger : colors.ink2,
          fontWeight: FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
