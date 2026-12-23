import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';

/// Facts as one wrapped line joined with dots, never as chips.
class FactsLine extends StatelessWidget {
  const new({required this.facts, this.color, this.style, super.key});

  final List<String> facts;
  final Color? color;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Text(
      // The dot stays with the fact before it when the line wraps.
      facts.join('\u00A0· '),
      semanticsLabel: facts.join(', '),
      style: (style ?? context.type.body.copyWith(height: 1.65)).copyWith(
        color: color ?? colors.ink.withValues(alpha: 0.78),
      ),
    );
  }
}
