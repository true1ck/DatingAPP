import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/controls.dart';
import 'package:mila/ui/components/row.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// Something to tick, such as "Also block Aarav".
class CheckRow extends StatelessWidget {
  const new({
    required this.title,
    required this.checked,
    required this.onChanged,
    this.subtitle,
    this.divider = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool checked;
  final ValueChanged<bool>? onChanged;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return MergeSemantics(
      child: Semantics(
        checked: checked,
        enabled: change != null,
        child: MilaRow(
          title: title,
          subtitle: subtitle,
          leading: MilaCheckMark(checked: checked),
          chevron: false,
          divider: divider,
          minHeight: MilaSizes.touch,
          titleStyle: context.type.body,
          onTap: change == null ? null : () => change(!checked),
        ),
      ),
    );
  }
}
