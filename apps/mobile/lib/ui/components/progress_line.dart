import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';
import 'package:mila/ui/tokens/shape.dart';

/// Two pixels of ink on a hairline: how far through a set of questions.
class ProgressLine extends StatelessWidget {
  const new({
    required this.step,
    required this.total,
    required this.semanticLabel,
    super.key,
  });

  final int step;
  final int total;

  /// For example "Question 6 of 12".
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fraction = total <= 0 ? 0.0 : (step / total).clamp(0.0, 1.0);
    return Semantics(
      label: semanticLabel,
      container: true,
      child: SizedBox(
        height: MilaSizes.progress,
        width: double.infinity,
        child: ColoredBox(
          color: colors.hairline,
          child: AnimatedFractionallySizedBox(
            duration: MilaMotion.of(context, MilaMotion.toggle),
            curve: MilaMotion.curve,
            alignment: AlignmentDirectional.centerStart,
            widthFactor: fraction,
            heightFactor: 1,
            child: ColoredBox(color: colors.ink),
          ),
        ),
      ),
    );
  }
}
