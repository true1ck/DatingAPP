import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/yes_to_link.dart';
import 'package:mila/ui/tokens/context.dart';

/// One profile prompt: the question small, the answer large in the serif, and
/// a way to say yes to it.
class PromptBlock extends StatelessWidget {
  const new({
    required this.question,
    required this.answer,
    this.yesLabel,
    this.onYes,
    super.key,
  }) : assert(onYes == null || yesLabel != null, 'A yes link needs a label');

  final String question;
  final String answer;

  /// "Yes to this".
  final String? yesLabel;

  /// Null hides the link.
  final VoidCallback? onYes;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.hairline)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(side, 30, side, onYes == null ? 30 : 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              question,
              style: context.type.label.copyWith(color: colors.ink2),
            ),
            const SizedBox(height: 10),
            Text(
              answer,
              style: context.type.promptAnswer.copyWith(color: colors.ink),
            ),
            if (onYes case final yes?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: YesToThisLink(
                  label: yesLabel!,
                  onPressed: yes,
                  semanticLabel: '$yesLabel, $question',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
