import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/type.dart';

/// A large serif figure: a live count, a price, a day of the month.
class BigNumber extends StatelessWidget {
  const new({
    required this.value,
    this.caption,
    this.size = 52,
    this.captionBeside = false,
    super.key,
  });

  /// Already formatted, for example "210", "₹399" or "Soon".
  final String value;
  final String? caption;

  /// Between 32 and 140.
  final double size;

  /// Caption on the same baseline instead of underneath.
  final bool captionBeside;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Already huge: it grows less than body text, and shrinks to fit.
    final number = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          value,
          maxLines: 1,
          style: MilaType.numeral.copyWith(
            fontSize: size,
            letterSpacing: -size * 0.025,
            color: colors.ink,
          ),
        ),
      ),
    );
    final words = caption;
    if (words == null) return number;
    final captionText = Text(
      words,
      style: context.type.body.copyWith(color: colors.ink2, fontSize: 14),
    );
    final large = MediaQuery.textScalerOf(context).scale(10) > 15;
    // With large text a short figure keeps its caption beside it, which is
    // half the height; a long one would leave the words no room.
    final stacked = !captionBeside || (large && value.length > 4);
    return MergeSemantics(
      child: stacked
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [number, captionText],
            )
          : Row(
              // Wrapped words would hang far below a shared baseline.
              crossAxisAlignment: large
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3),
                  style: MilaType.numeral.copyWith(
                    fontSize: size,
                    letterSpacing: -size * 0.025,
                    color: colors.ink,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: captionText),
              ],
            ),
    );
  }
}
