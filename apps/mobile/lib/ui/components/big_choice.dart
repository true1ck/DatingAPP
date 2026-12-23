import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/context.dart';

/// Answers as large serif lines, such as "Yes, I'd like to".
class BigChoice extends StatelessWidget {
  const new({
    required this.options,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final List<String> options;
  final int? selected;
  final ValueChanged<int>? onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final change = onSelected;
    final line = BorderSide(color: colors.hairline);
    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: BoxDecoration(border: Border(top: line)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 64),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(border: Border(bottom: line)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            option,
                            style: context.type.title.copyWith(
                              color: index == selected
                                  ? colors.ink
                                  : colors.ink2,
                            ),
                          ),
                        ),
                        if (index == selected)
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsetsDirectional.only(start: 12),
                            decoration: BoxDecoration(
                              color: colors.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
