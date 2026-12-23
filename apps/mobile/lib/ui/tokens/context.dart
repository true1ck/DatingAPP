import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/colors.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/type.dart';

extension MilaBuildContext on BuildContext {
  /// The colour roles of the surrounding theme.
  MilaColors get colors =>
      Theme.of(this).extension<MilaColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? MilaPalette.dark
          : MilaPalette.light);

  /// The type scale for this window: smaller headlines on small screens.
  MilaTypeScale get type {
    final size = MediaQuery.sizeOf(this);
    return size.width < 360 || size.height < 640
        ? MilaTypeScale.compact
        : MilaTypeScale.regular;
  }

  /// Side padding of a screen: tighter below 360 wide.
  double get screenPadding => MediaQuery.sizeOf(this).width < 360
      ? MilaScreenPadding.small
      : MilaScreenPadding.normal;
}
