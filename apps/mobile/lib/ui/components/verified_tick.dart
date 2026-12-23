import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';

/// The small round check beside a verified name.
class VerifiedTick extends StatelessWidget {
  const new({required this.semanticLabel, this.size = 15, super.key});

  /// "Verified".
  final String semanticLabel;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: semanticLabel,
      image: true,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: colors.ink, shape: BoxShape.circle),
        child: MilaIcon(
          const MilaIconData('M5 12.5l4.5 4.5L19 7', strokeWidth: 3.6),
          size: size * 0.7,
          color: colors.paper,
        ),
      ),
    );
  }
}
