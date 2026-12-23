import 'package:material_ui/material_ui.dart';

/// The colour roles of version 3. Values come from
/// `packages/design-tokens/tokens.json` through `palette.g.dart`.
@immutable
class MilaColors extends ThemeExtension<MilaColors> {
  const new({
    required this.paper,
    required this.soft,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.hairline,
    required this.fieldLine,
    required this.chipLine,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.danger,
    required this.onDanger,
  });

  /// Page background.
  final Color paper;

  /// Quiet fill: the "why you two" band, loading blocks, photo tiles.
  final Color soft;

  /// Text and primary fills.
  final Color ink;

  /// Secondary text. The lightest colour allowed for text.
  final Color ink2;

  /// Disabled marks and decoration only, never text.
  final Color ink3;

  /// Row separators and other decorative lines.
  final Color hairline;

  /// Edges a control cannot be seen without: inputs, radios, switches.
  final Color fieldLine;

  /// The decorative edge of a chip, which its label already identifies.
  final Color chipLine;

  /// Persimmon: the yes action and live states.
  final Color accent;

  /// Text on [accent].
  final Color onAccent;

  /// Persimmon dark enough for small text on [paper] and [soft].
  final Color accentText;

  /// Destructive actions and errors.
  final Color danger;

  /// Text on [danger].
  final Color onDanger;

  @override
  MilaColors copyWith({
    Color? paper,
    Color? soft,
    Color? ink,
    Color? ink2,
    Color? ink3,
    Color? hairline,
    Color? fieldLine,
    Color? chipLine,
    Color? accent,
    Color? onAccent,
    Color? accentText,
    Color? danger,
    Color? onDanger,
  }) => MilaColors(
    paper: paper ?? this.paper,
    soft: soft ?? this.soft,
    ink: ink ?? this.ink,
    ink2: ink2 ?? this.ink2,
    ink3: ink3 ?? this.ink3,
    hairline: hairline ?? this.hairline,
    fieldLine: fieldLine ?? this.fieldLine,
    chipLine: chipLine ?? this.chipLine,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    accentText: accentText ?? this.accentText,
    danger: danger ?? this.danger,
    onDanger: onDanger ?? this.onDanger,
  );

  @override
  MilaColors lerp(MilaColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return MilaColors(
      paper: mix(paper, other.paper),
      soft: mix(soft, other.soft),
      ink: mix(ink, other.ink),
      ink2: mix(ink2, other.ink2),
      ink3: mix(ink3, other.ink3),
      hairline: mix(hairline, other.hairline),
      fieldLine: mix(fieldLine, other.fieldLine),
      chipLine: mix(chipLine, other.chipLine),
      accent: mix(accent, other.accent),
      onAccent: mix(onAccent, other.onAccent),
      accentText: mix(accentText, other.accentText),
      danger: mix(danger, other.danger),
      onDanger: mix(onDanger, other.onDanger),
    );
  }
}
