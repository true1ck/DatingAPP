import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';

/// The head of a content screen: a small label, a serif heading and a line of
/// explanation.
class MilaHeading extends StatelessWidget {
  const new({
    required this.title,
    this.kicker,
    this.subtitle,
    this.large = false,
    super.key,
  });

  final String title;

  /// Above the title, for example "Weekends · 6 of 12".
  final String? kicker;
  final String? subtitle;

  /// Page titles such as "Events" use the larger face.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (kicker case final text?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(text, style: type.label.copyWith(color: colors.ink2)),
          ),
        Semantics(
          header: true,
          child: _WholeWords(
            title,
            style: (large ? type.display : type.headline).copyWith(
              color: colors.ink,
            ),
          ),
        ),
        if (subtitle case final text?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(text, style: type.body.copyWith(color: colors.ink2)),
          ),
      ],
    );
  }
}

/// Text that never breaks inside a word: when the longest one is wider than the
/// column, as large text can make it, all of it is set a little smaller.
class _WholeWords extends StatelessWidget {
  const new(this.text, {required this.style});

  final String text;
  final TextStyle style;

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
      return Text(
        text,
        style: widest <= room
            ? style
            : style.copyWith(fontSize: style.fontSize! * room / widest * 0.97),
      );
    },
  );
}
