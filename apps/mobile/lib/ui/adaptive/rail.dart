import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/tab_bar.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';

/// The tabs down the side, for wide and short windows.
class MilaRail extends StatelessWidget {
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
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final rail = Builder(
      builder: (context) {
        final colors = context.colors;
        return Material(
          color: colors.paper,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: BorderDirectional(
                end: BorderSide(color: colors.hairline),
              ),
            ),
            child: SafeArea(
              right: false,
              child: SizedBox(
                width: MilaSizes.rail,
                height: double.infinity,
                child: Center(
                  child: SingleChildScrollView(
                    primary: false,
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.3,
                      child: Semantics(
                        role: SemanticsRole.tabBar,
                        explicitChildNodes: true,
                        container: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (index, tab) in tabs.indexed)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                  horizontal: 4,
                                ),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: MilaTabItem(
                                    tab: tab,
                                    selected: index == currentIndex,
                                    onTap: () => onTap(index),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return dark ? Theme(data: photoTheme(), child: rail) : rail;
  }
}
