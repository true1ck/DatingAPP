import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/context.dart';

/// Choices as words, the chosen one underlined in ink. Used for filters and
/// short answers.
class TextOptions extends StatelessWidget {
  const new({
    required this.options,
    required this.selected,
    required this.onSelected,
    this.spacing = 20,
    this.fontSize = 15,
    this.padding = 0,
    this.label,
    super.key,
  });

  /// What the choices are about, read with them as the name of the group.
  final String? label;

  final List<String> options;

  /// Index into [options]; null selects nothing.
  final int? selected;

  /// Null disables the choices.
  final ValueChanged<int>? onSelected;
  final double spacing;
  final double fontSize;

  /// Room beside each word, under its line. With none, the words line up with
  /// the column above and the space after each word is part of its target.
  final double padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final change = onSelected;
    final flush = padding == 0;
    final choices = Material(
      type: MaterialType.transparency,
      child: Wrap(
        spacing: flush ? 0 : spacing,
        children: [
          for (final (index, option) in options.indexed)
            Semantics(
              button: true,
              inMutuallyExclusiveGroup: true,
              checked: index == selected,
              child: InkWell(
                onTap: change == null
                    ? null
                    : () {
                        unawaited(HapticFeedback.selectionClick());
                        change(index);
                      },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  // The touch target may reach past the word.
                  child: Align(
                    alignment: flush
                        ? AlignmentDirectional.centerStart
                        : Alignment.center,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Container(
                      margin: EdgeInsetsDirectional.only(
                        end: flush ? spacing : 0,
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: padding,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            width: 1.5,
                            color: index == selected
                                ? colors.ink
                                : colors.ink.withAlpha(0),
                          ),
                        ),
                      ),
                      child: Text(
                        option,
                        style: context.type.button.copyWith(
                          fontSize: fontSize,
                          color: index == selected ? colors.ink : colors.ink2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final name = label;
    if (name == null) return choices;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.radioGroup,
      label: name,
      child: choices,
    );
  }
}
