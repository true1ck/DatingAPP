import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';

/// When something closes, written out as a day and a time. It does not tick.
class DeadlineText extends StatelessWidget {
  const new(this.text, {this.color, this.textAlign, super.key});

  /// Already formatted.
  final String text;
  final Color? color;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: textAlign,
    style: context.type.label.copyWith(
      color: color ?? context.colors.ink2,
      fontWeight: FontWeight.w400,
    ),
  );
}
