import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/busy_semantics.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/press_scale.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/type.dart';

enum MilaButtonVariant {
  /// Ink fill: the main action of a screen.
  primary,

  /// White fill, for black screens and photos.
  white,

  /// Ink outline.
  outline,

  /// White outline, for black screens and photos.
  outlineOnDark,

  /// Underlined text.
  text,

  /// Persimmon fill. Only for "Get help now".
  accent,

  /// Red fill: report, block, delete.
  destructive,

  /// Red underlined text, such as "Delete my account".
  destructiveText,
}

class MilaButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.variant = MilaButtonVariant.primary,
    this.loading = false,
    this.expand = true,
    this.icon,
    this.semanticLabel,
    this.height,
    super.key,
  });

  final String label;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final MilaButtonVariant variant;

  /// Shows a spinner and ignores taps.
  final bool loading;

  /// Fill the available width.
  final bool expand;
  final MilaIconData? icon;

  /// Read aloud instead of [label], when the label alone is not enough.
  final String? semanticLabel;

  /// Minimum height, 54 by default; text variants are 48.
  final double? height;

  static void _nothing() {}

  bool get _isText =>
      variant == MilaButtonVariant.text ||
      variant == MilaButtonVariant.destructiveText;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const photo = MilaPalette.photo;
    final (Color? fill, Color foreground, Color? edge) = switch (variant) {
      MilaButtonVariant.primary => (colors.ink, colors.paper, null),
      MilaButtonVariant.white => (photo.ink, photo.paper, null),
      MilaButtonVariant.outline => (null, colors.ink, colors.ink),
      MilaButtonVariant.outlineOnDark => (null, photo.ink, photo.ink),
      MilaButtonVariant.text => (null, colors.ink, null),
      MilaButtonVariant.accent => (colors.accent, colors.onAccent, null),
      MilaButtonVariant.destructive => (colors.danger, colors.onDanger, null),
      MilaButtonVariant.destructiveText => (null, colors.danger, null),
    };
    final enabled = onPressed != null && !loading;
    // While loading the button keeps its colours; only a disabled one fades.
    final faded = onPressed == null && !loading;
    final shown = faded ? colors.ink2 : foreground;
    // On black a dimmed outline still reads as a button that works, so a
    // disabled one is filled like the others and has no edge.
    final flat = faded && variant == MilaButtonVariant.outlineOnDark;
    final minHeight = height ?? (_isText ? 48.0 : 54.0);

    var style = ButtonStyle(
      textStyle: WidgetStatePropertyAll(
        _isText
            ? MilaType.button.copyWith(
                decoration: TextDecoration.underline,
                decorationColor: shown,
                decorationThickness: 1,
              )
            : MilaType.button,
      ),
      minimumSize: WidgetStatePropertyAll(
        Size(expand ? double.infinity : 48, minHeight),
      ),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: _isText ? 8 : 18, vertical: 12),
      ),
      // Transparent, not null: null would fall back to the filled default.
      backgroundColor: WidgetStatePropertyAll(
        flat
            ? colors.soft
            : fill == null
            ? Colors.transparent
            : (faded ? colors.soft : fill),
      ),
      foregroundColor: WidgetStatePropertyAll(shown),
      iconColor: WidgetStatePropertyAll(shown),
      overlayColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.focused)
            ? foreground.withValues(alpha: 0.10)
            : null,
      ),
      // No outline of its own for focus, which a touch can leave behind and
      // would read as an error or a choice made. `FocusRing` marks where the
      // keyboard is.
      side: WidgetStatePropertyAll(
        edge == null || flat
            ? BorderSide.none
            : BorderSide(color: faded ? colors.ink3 : edge),
      ),
    );
    // A text button placed inline keeps its text aligned with the column.
    if (_isText && !expand) {
      style = style.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 10),
        ),
      );
    }

    final text = Text(label, textAlign: TextAlign.center);
    final glyph = icon;
    var content = glyph == null
        ? text
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MilaIcon(glyph, size: 18, color: shown),
              const SizedBox(width: 8),
              Flexible(child: text),
            ],
          );
    if (loading) {
      // Keep the size the label would give, so nothing jumps.
      content = Stack(
        alignment: Alignment.center,
        children: [
          Visibility(
            visible: false,
            maintainSize: true,
            maintainState: true,
            maintainAnimation: true,
            child: content,
          ),
          SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: shown),
          ),
        ],
      );
    } else if (semanticLabel != null) {
      content = Semantics(
        label: semanticLabel,
        excludeSemantics: true,
        child: content,
      );
    }

    // While working it stays a button that does nothing: a disabled one loses
    // its place in the keyboard's order, which moves on to whatever is next,
    // such as a destructive action.
    final onTap = loading ? _nothing : onPressed;
    if (loading) {
      style = style.copyWith(
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.progress),
        enableFeedback: false,
      );
    }
    return PressScale(
      enabled: enabled,
      child: BusySemantics(
        busy: loading,
        label: semanticLabel ?? label,
        child: _isText
            ? TextButton(onPressed: onTap, style: style, child: content)
            : FilledButton(onPressed: onTap, style: style, child: content),
      ),
    );
  }
}
