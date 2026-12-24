import 'package:flutter/widgets.dart';

/// Text that never breaks inside a word: when the longest one is wider than the
/// column, as large text or a long name can make it, all of it is set a little
/// smaller.
class WholeWords extends StatelessWidget {
  const new(this.text, {required this.style, this.builder, super.key});

  /// The words that must stay whole.
  final String text;
  final TextStyle style;

  /// What to show in the style that fits, when it is more than [text] alone.
  final Widget Function(TextStyle style)? builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final widest = painter.minIntrinsicWidth;
      painter.dispose();
      final room = constraints.maxWidth;
      // A touch under the exact ratio: letter spacing does not shrink with it.
      final fitted = widest <= room
          ? style
          : style.copyWith(fontSize: style.fontSize! * room / widest * 0.97);
      return builder?.call(fitted) ?? Text(text, style: fitted);
    },
  );
}
