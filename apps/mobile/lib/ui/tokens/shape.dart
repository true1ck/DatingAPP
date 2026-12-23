import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/palette.g.dart';

/// Fixed sizes of version 3. Heights of anything with text are minimums.
abstract final class MilaSizes {
  static const double button = 54;
  static const double yes = 56;
  static const double row = 58;
  static const double stepRow = 68;
  static const double chip = 42;
  static const double touch = 48;
  static const double tabBar = 58;
  static const double rail = 80;

  /// The narrowest side of a fold that still holds a column.
  static const double pane = 240;
  static const double line = 1;
  static const double progress = 2;
  static const double balance = 3;
  static const double tick = 2.5;

  /// Widest text column on large windows.
  static const double content = 560;

  /// Widest detail pane beside a list.
  static const double detail = 720;

  /// Widest centred sheet.
  static const double sheetPanel = 520;

  /// Blur behind translucent bars.
  static const double barBlur = 20;
}

abstract final class MilaBorders {
  static const BorderRadius thumb = BorderRadius.all(
    Radius.circular(MilaRadius.thumb),
  );
  static const BorderRadius chip = BorderRadius.all(
    Radius.circular(MilaRadius.chip),
  );
  static const BorderRadius button = BorderRadius.all(
    Radius.circular(MilaRadius.button),
  );
  static const BorderRadius sheetTop = BorderRadius.vertical(
    top: Radius.circular(MilaRadius.sheet),
  );
  static const BorderRadius sheet = BorderRadius.all(
    Radius.circular(MilaRadius.sheet),
  );
}

/// The only gradient in the design: it keeps type readable on a photo.
abstract final class MilaScrim {
  static const LinearGradient photoBottom = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: MilaScrimTokens.photoBottom,
    stops: MilaScrimTokens.stops,
  );

  /// Above words laid on a photo: from nothing to the least shade that keeps
  /// white type readable.
  static const LinearGradient lead = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [_clear, MilaScrimTokens.underText],
  );

  /// Under the words, from that least shade to nearly solid.
  static final LinearGradient words = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [MilaScrimTokens.underText, MilaScrimTokens.photoBottom.last],
  );

  /// From the top, behind status text, ticks and back buttons: the least shade
  /// down to [solid] of the height, then fading out.
  static LinearGradient top(double solid) => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: const [
      MilaScrimTokens.underText,
      MilaScrimTokens.underText,
      _clear,
    ],
    stops: [0, solid, 1],
  );

  /// Height of the solid part below the status bar, and of the fade after it.
  static const double topSolid = 56;
  static const double topFade = 72;

  static const Color _clear = Color.fromARGB(0, 10, 10, 10);
}
