import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A line in a list, at least 58 high, closed by a hairline. It has no side
/// padding of its own.
class MilaRow extends StatelessWidget {
  const new({
    required this.title,
    this.subtitle,
    this.kicker,
    this.leading,
    this.trailing,
    this.onTap,
    this.chevron,
    this.danger = false,
    this.divider = true,
    this.titleStyle,
    this.minHeight = MilaSizes.row,
    this.stackTrailing = true,
    super.key,
  });

  final String title;
  final String? subtitle;

  /// A small grey label above the title.
  final String? kicker;
  final Widget? leading;

  /// A switch, a status word, a radio or other control.
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Defaults to true for a tappable row without [trailing].
  final bool? chevron;
  final bool danger;
  final bool divider;
  final TextStyle? titleStyle;
  final double minHeight;

  /// At large text, put [trailing] under the words instead of beside them.
  final bool stackTrailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final showChevron = chevron ?? (onTap != null && trailing == null);
    final stacked =
        stackTrailing &&
        trailing != null &&
        MediaQuery.textScalerOf(context).scale(10) > 15;

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (kicker case final text?)
          Text(text, style: type.small.copyWith(color: colors.ink2)),
        Text(
          title,
          style: (titleStyle ?? type.bodyStrong).copyWith(
            color: danger ? colors.danger : colors.ink,
          ),
        ),
        if (subtitle case final text?)
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(text, style: type.small.copyWith(color: colors.ink2)),
          ),
      ],
    );

    final line = Row(
      children: [
        if (leading case final widget?) ...[widget, const SizedBox(width: 14)],
        Expanded(child: words),
        if (trailing != null && !stacked) ...[
          const SizedBox(width: 14),
          trailing!,
        ],
        if (showChevron) ...[
          const SizedBox(width: 14),
          MilaIcon(MilaIcons.chevronRight, size: 18, color: colors.ink),
        ],
      ],
    );

    Widget body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            line,
            if (stacked)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: trailing,
                ),
              ),
          ],
        ),
      ),
    );
    if (divider) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.hairline)),
        ),
        child: body,
      );
    }
    final tap = onTap;
    if (tap == null) return body;
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        button: true,
        child: InkWell(onTap: tap, child: body),
      ),
    );
  }
}

/// Rows under a shared top hairline.
class MilaRowGroup extends StatelessWidget {
  const new({required this.children, this.topLine = true, super.key});

  final List<Widget> children;
  final bool topLine;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: topLine
          ? Border(top: BorderSide(color: context.colors.hairline))
          : null,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}
