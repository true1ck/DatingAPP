import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/whole_words.dart';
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
          child: WholeWords(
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
