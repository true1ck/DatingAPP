import 'dart:math' as math;
import 'dart:ui' show ImageFilter, SemanticsRole;

import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// One of the four destinations, for the tab bar or the rail.
@immutable
class MilaTab {
  const new({required this.icon, required this.label, this.badgeLabel});

  final MilaIconData icon;
  final String label;

  /// Non-null shows a dot, and is read aloud: for example "1 unread".
  final String? badgeLabel;
}

/// The translucent bottom bar: a hairline on top, four icons with names, the
/// open one in ink with a persimmon dot.
class MilaTabBar extends StatelessWidget {
  const new({
    required this.tabs,
    required this.currentIndex,
    required this.onTap,
    this.dark = false,
    super.key,
  });

  final List<MilaTab> tabs;
  final int currentIndex;
  final ValueChanged<int> onTap;

  /// Over a photo screen.
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final bar = Builder(
      builder: (context) {
        final colors = context.colors;
        final opaque = MediaQuery.highContrastOf(context);
        final bottom = math.max(MediaQuery.paddingOf(context).bottom, 8);
        Widget content = DecoratedBox(
          decoration: BoxDecoration(
            color: colors.paper.withValues(alpha: opaque ? 1 : 0.92),
            border: Border(top: BorderSide(color: colors.hairline)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, bottom.toDouble()),
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: Semantics(
                  role: SemanticsRole.tabBar,
                  explicitChildNodes: true,
                  container: true,
                  child: Row(
                    children: [
                      for (final (index, tab) in tabs.indexed)
                        Expanded(
                          child: MilaTabItem(
                            tab: tab,
                            selected: index == currentIndex,
                            onTap: () => onTap(index),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        if (!opaque) {
          content = ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: MilaSizes.barBlur,
                sigmaY: MilaSizes.barBlur,
              ),
              child: content,
            ),
          );
        }
        return content;
      },
    );
    return dark ? Theme(data: photoTheme(), child: bar) : bar;
  }
}

/// A destination in the bar or the rail.
class MilaTabItem extends StatelessWidget {
  const new({
    required this.tab,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final MilaTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = selected ? colors.ink : colors.ink2;
    // The ink response stays in the semantics tree: it is what says where the
    // keyboard is.
    return MergeSemantics(
      child: Semantics(
        role: SemanticsRole.tab,
        selected: selected,
        label: [tab.label, ?tab.badgeLabel].join(', '),
        child: InkResponse(
          onTap: onTap,
          containedInkWell: true,
          highlightShape: BoxShape.rectangle,
          borderRadius: MilaBorders.button,
          child: ExcludeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: MilaSizes.tabBar - 4,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      MilaIcon(tab.icon, color: color),
                      if (tab.badgeLabel != null)
                        PositionedDirectional(
                          top: -1,
                          end: -3,
                          child: _Dot(color: colors.accent, size: 7),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tab.label,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: context.type.tab.copyWith(color: color),
                  ),
                  const SizedBox(height: 4),
                  _Dot(
                    color: selected
                        ? colors.accent
                        : colors.accent.withAlpha(0),
                    size: 4,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const new({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
