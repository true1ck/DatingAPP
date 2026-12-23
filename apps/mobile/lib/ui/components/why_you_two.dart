import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';

/// The band that says why two people were introduced.
class WhyYouTwo extends StatelessWidget {
  const new({required this.label, required this.text, super.key});

  /// "Why you two".
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    return ColoredBox(
      color: colors.soft,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: side, vertical: 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                label,
                style: context.type.label.copyWith(color: colors.accentText),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              text,
              style: context.type.whyYouTwo.copyWith(color: colors.ink),
            ),
          ],
        ),
      ),
    );
  }
}
