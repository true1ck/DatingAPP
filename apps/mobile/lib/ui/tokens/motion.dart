import 'package:flutter/widgets.dart';

abstract final class MilaMotion {
  /// Press feedback.
  static const Duration press = Duration(milliseconds: 150);

  /// Switches and selections.
  static const Duration toggle = Duration(milliseconds: 250);

  /// Sheets arriving.
  static const Duration sheet = Duration(milliseconds: 420);

  /// Sheets leaving.
  static const Duration sheetExit = Duration(milliseconds: 260);

  /// Headline and photo entrances.
  static const Duration rise = Duration(milliseconds: 600);

  /// Delay between rising items.
  static const Duration stagger = Duration(milliseconds: 120);

  /// A photo fading in once decoded.
  static const Duration fade = Duration(milliseconds: 250);

  /// Loading blocks only appear if loading takes longer than this.
  static const Duration skeletonDelay = Duration(milliseconds: 150);

  static const Cubic curve = Cubic(0.16, 1, 0.3, 1);

  /// How far a rising item travels.
  static const double riseOffset = 18;

  /// True when the member asked the system to reduce motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or nothing when motion is reduced.
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}
