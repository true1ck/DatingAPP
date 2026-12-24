import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/press_scale.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';
import 'package:mila/ui/tokens/shape.dart';

/// A square-cornered choice. Selected is ink with white words and no tick.
class MilaChip extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.exclusive = false,
    super.key,
  });

  final String label;
  final bool selected;

  /// One of a set of which only one can be chosen, read as a radio button
  /// rather than a checkbox.
  final bool exclusive;

  /// Null disables the chip.
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final change = onSelected;
    final enabled = change != null;
    return PressScale(
      enabled: enabled,
      child: Semantics(
        checked: selected,
        inMutuallyExclusiveGroup: exclusive,
        enabled: enabled,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: MilaBorders.chip,
            onTap: enabled
                ? () {
                    unawaited(HapticFeedback.selectionClick());
                    change(!selected);
                  }
                : null,
            // The chip is 42 high; the touch area is 48.
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: AnimatedContainer(
                duration: MilaMotion.of(context, MilaMotion.press),
                constraints: const BoxConstraints(
                  minHeight: MilaSizes.chip,
                  minWidth: MilaSizes.touch,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: selected ? colors.ink : colors.paper,
                  borderRadius: MilaBorders.chip,
                  border: Border.all(
                    color: selected ? colors.ink : colors.chipLine,
                  ),
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    label,
                    style: context.type.body.copyWith(
                      color: selected
                          ? colors.paper
                          : enabled
                          ? colors.ink
                          : colors.ink2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chips that wrap.
class MilaChips extends StatelessWidget {
  const new({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 8, runSpacing: 2, children: children);
}
