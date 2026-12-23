import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/row.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';
import 'package:mila/ui/tokens/type.dart';

enum StatusTone {
  done,

  /// Needs the member now.
  active,

  /// Waiting on someone else, or not yet reached.
  pending,
}

/// A step and where it stands. With a [number] it is a numbered list in which
/// finished steps carry a tick.
class StatusRow extends StatelessWidget {
  const new({
    required this.label,
    required this.status,
    required this.tone,
    this.number,
    this.subtitle,
    this.onTap,
    super.key,
  });

  final String label;

  /// "Done", "Next", "In review".
  final String status;
  final StatusTone tone;
  final int? number;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final step = number;
    final tick = step != null && tone == StatusTone.done;
    return MergeSemantics(
      child: MilaRow(
        title: label,
        subtitle: subtitle,
        onTap: onTap,
        chevron: false,
        minHeight: step == null ? MilaSizes.row : MilaSizes.stepRow,
        titleStyle: step == null ? context.type.body : null,
        leading: step == null
            ? null
            : ExcludeSemantics(
                child: SizedBox(
                  width: 28,
                  child: Text(
                    '$step',
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    style: MilaType.numeral.copyWith(
                      fontSize: 30,
                      color: tone == StatusTone.done ? colors.ink2 : colors.ink,
                    ),
                  ),
                ),
              ),
        stackTrailing: !tick,
        trailing: tick
            ? MilaIcon(
                MilaIcons.check,
                size: 20,
                color: colors.ink,
                semanticLabel: status,
              )
            : Text(
                status,
                style: context.type.label.copyWith(
                  color: switch (tone) {
                    StatusTone.done => colors.ink,
                    StatusTone.active => colors.accentText,
                    StatusTone.pending => colors.ink2,
                  },
                ),
              ),
      ),
    );
  }
}
