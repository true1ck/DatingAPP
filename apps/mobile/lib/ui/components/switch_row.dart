import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/controls.dart';
import 'package:mila/ui/components/row.dart';

/// A setting that is on or off. The whole row toggles it.
class SwitchRow extends StatelessWidget {
  const new({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.divider = true,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool value;

  /// Null shows the value without allowing a change.
  final ValueChanged<bool>? onChanged;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: change != null,
        child: MilaRow(
          title: title,
          subtitle: subtitle,
          trailing: MilaSwitchMark(value: value),
          chevron: false,
          divider: divider,
          stackTrailing: false,
          onTap: change == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  change(!value);
                },
        ),
      ),
    );
  }
}
