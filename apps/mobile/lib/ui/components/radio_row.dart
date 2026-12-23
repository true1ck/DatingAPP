import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/controls.dart';
import 'package:mila/ui/components/row.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// One choice among several. The radio sits at the end, or at the start when
/// [leading].
class RadioRow extends StatelessWidget {
  const new({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.leading = false,
    this.danger = false,
    this.minHeight = MilaSizes.touch + 2,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;
  final bool leading;
  final bool danger;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final mark = MilaRadio(selected: selected);
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: MilaRow(
          title: title,
          subtitle: subtitle,
          leading: leading ? mark : null,
          trailing: leading ? null : mark,
          chevron: false,
          danger: danger,
          onTap: onTap,
          minHeight: minHeight,
          stackTrailing: false,
          titleStyle: subtitle == null
              ? context.type.body
              : context.type.bodyStrong,
        ),
      ),
    );
  }
}
