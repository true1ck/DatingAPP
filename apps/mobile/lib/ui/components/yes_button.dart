import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/busy_semantics.dart';
import 'package:mila/ui/components/press_scale.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/shape.dart';
import 'package:mila/ui/tokens/type.dart';

/// The accent pill with a serif italic label, kept for saying yes so that the
/// colour stays meaningful.
class YesButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.expand = false,
    super.key,
  });

  /// For example "Yes to Aarav" or "Send yes".
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onPressed != null && !loading;
    final faded = onPressed == null && !loading;
    final foreground = faded ? colors.ink2 : colors.onAccent;
    final text = Text(label, textAlign: TextAlign.center);
    return PressScale(
      scale: 0.94,
      enabled: enabled,
      child: BusySemantics(
        busy: loading,
        label: label,
        child: FilledButton(
          // While working it stays a button that does nothing, so that the
          // keyboard stays where it is.
          onPressed: loading
              ? () {}
              : enabled
              ? () {
                  unawaited(HapticFeedback.mediumImpact());
                  onPressed!();
                }
              : null,
          style: ButtonStyle(
            textStyle: WidgetStatePropertyAll(MilaType.yes),
            backgroundColor: WidgetStatePropertyAll(
              faded ? colors.soft : colors.accent,
            ),
            foregroundColor: WidgetStatePropertyAll(foreground),
            minimumSize: WidgetStatePropertyAll(
              Size(expand ? double.infinity : 120, MilaSizes.yes),
            ),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 26, vertical: 10),
            ),
            shape: const WidgetStatePropertyAll(StadiumBorder()),
            // `FocusRing` marks where the keyboard is.
            side: const WidgetStatePropertyAll(BorderSide.none),
          ),
          child: loading
              ? Stack(
                  alignment: Alignment.center,
                  children: [
                    Visibility(
                      visible: false,
                      maintainSize: true,
                      maintainState: true,
                      maintainAnimation: true,
                      child: text,
                    ),
                    SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    ),
                  ],
                )
              : text,
        ),
      ),
    );
  }
}
