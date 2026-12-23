import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/type.dart';

/// "Yes to this" under a prompt, or in a blurred dark pill on a photo.
class YesToThisLink extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.onPhoto = false,
    this.semanticLabel,
    super.key,
  });

  final String label;
  final VoidCallback onPressed;
  final bool onPhoto;

  /// Names what is being said yes to, so the links can be told apart.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final color = onPhoto ? MilaPalette.photo.ink : context.colors.accentText;
    final button = TextButton(
      onPressed: onPressed,
      style: ButtonStyle(
        textStyle: WidgetStatePropertyAll(
          MilaType.button.copyWith(fontSize: 14),
        ),
        foregroundColor: WidgetStatePropertyAll(color),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)
              ? color.withValues(alpha: 0.10)
              : null,
        ),
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: onPhoto ? 16 : 0, vertical: 8),
        ),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
      ),
      child: Semantics(
        label: semanticLabel,
        excludeSemantics: semanticLabel != null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(label)),
            const SizedBox(width: 6),
            MilaIcon(MilaIcons.arrowRight, size: 16, color: color),
          ],
        ),
      ),
    );
    if (!onPhoto) return button;
    return ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: ColoredBox(
          color: MilaPalette.photo.paper.withValues(alpha: 0.55),
          child: button,
        ),
      ),
    );
  }
}
