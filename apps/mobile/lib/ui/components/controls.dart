import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';

/// The drawn radio, switch and tick box. They show a state and take no taps;
/// the row around them does, and carries the semantics.
class MilaRadio extends StatelessWidget {
  const new({required this.selected, super.key});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: MilaMotion.of(context, MilaMotion.press),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: selected
            ? Border.all(color: colors.ink, width: 7)
            : Border.all(color: colors.fieldLine, width: 1.5),
      ),
    );
  }
}

class MilaSwitchMark extends StatelessWidget {
  const new({required this.value, super.key});

  final bool value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final duration = MilaMotion.of(context, MilaMotion.toggle);
    return AnimatedContainer(
      duration: duration,
      curve: MilaMotion.curve,
      width: 50,
      height: 30,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: value ? colors.ink : colors.fieldLine,
        borderRadius: const BorderRadius.all(Radius.circular(15)),
      ),
      child: AnimatedAlign(
        duration: duration,
        curve: MilaMotion.curve,
        alignment: value
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: colors.paper,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

class MilaCheckMark extends StatelessWidget {
  const new({required this.checked, super.key});

  final bool checked;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: MilaMotion.of(context, MilaMotion.press),
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: checked ? colors.ink : colors.ink.withAlpha(0),
        borderRadius: const BorderRadius.all(Radius.circular(5)),
        border: Border.all(
          color: checked ? colors.ink : colors.fieldLine,
          width: 1.5,
        ),
      ),
      child: checked
          ? MilaIcon(MilaIcons.check, size: 16, color: colors.paper)
          : null,
    );
  }
}
