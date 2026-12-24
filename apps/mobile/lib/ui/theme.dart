import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/licenses.dart';
import 'package:mila/ui/tokens/colors.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/shape.dart';
import 'package:mila/ui/tokens/type.dart';

/// The theme of content screens, light or dark.
ThemeData milaTheme(Brightness brightness) => _build(
  brightness == Brightness.dark ? MilaPalette.dark : MilaPalette.light,
  brightness,
);

/// The theme of the black screens that carry photographs: welcome, reveal,
/// introductions, mutual and date day. Same in light and dark mode.
ThemeData photoTheme() => _build(MilaPalette.photo, Brightness.dark);

/// Status and navigation bar styles for a screen whose background is [colors].
SystemUiOverlayStyle milaOverlayStyle(MilaColors colors) {
  final dark = colors.paper.computeLuminance() < 0.5;
  return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
      .copyWith(
        statusBarColor: colors.paper.withAlpha(0),
        systemNavigationBarColor: colors.paper,
        systemNavigationBarDividerColor: colors.paper,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
      );
}

Widget _back(BuildContext context) => const MilaIcon(MilaIcons.back, size: 24);

ThemeData _build(MilaColors c, Brightness brightness) {
  registerMilaLicenses();
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.ink,
    onPrimary: c.paper,
    primaryContainer: c.soft,
    onPrimaryContainer: c.ink,
    secondary: c.accent,
    onSecondary: c.onAccent,
    secondaryContainer: c.soft,
    onSecondaryContainer: c.ink,
    error: c.danger,
    onError: c.onDanger,
    surface: c.paper,
    onSurface: c.ink,
    onSurfaceVariant: c.ink2,
    surfaceContainerLowest: c.paper,
    surfaceContainerLow: c.paper,
    surfaceContainer: c.soft,
    surfaceContainerHigh: c.soft,
    surfaceContainerHighest: c.soft,
    outline: c.fieldLine,
    outlineVariant: c.hairline,
    inverseSurface: c.ink,
    onInverseSurface: c.paper,
    surfaceTint: c.paper.withAlpha(0),
    shadow: c.paper.withAlpha(0),
  );
  final text = MilaType.textTheme(c.ink, c.ink2);
  const buttonShape = RoundedRectangleBorder(borderRadius: MilaBorders.button);
  final buttonBase = ButtonStyle(
    textStyle: WidgetStatePropertyAll(MilaType.button),
    minimumSize: const WidgetStatePropertyAll(Size(64, MilaSizes.button)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    ),
    shape: const WidgetStatePropertyAll(buttonShape),
    elevation: const WidgetStatePropertyAll(0),
  );
  UnderlineInputBorder underline(Color color, [double width = 1]) =>
      UnderlineInputBorder(
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.paper,
    canvasColor: c.paper,
    textTheme: text,
    primaryTextTheme: text,
    extensions: [c],
    splashFactory: NoSplash.splashFactory,
    highlightColor: c.ink.withValues(alpha: 0.05),
    hoverColor: c.ink.withValues(alpha: 0.04),
    focusColor: c.ink.withValues(alpha: 0.10),
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    iconTheme: IconThemeData(color: c.ink, size: 22),
    // Material's own back button labels its icon as well as its tooltip on
    // Android, and a browser reads both: "Back Back".
    actionIconTheme: const ActionIconThemeData(backButtonIconBuilder: _back),
    dividerTheme: DividerThemeData(
      color: c.hairline,
      thickness: MilaSizes.line,
      space: MilaSizes.line,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.paper,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: milaOverlayStyle(c),
      titleTextStyle: MilaType.bodyStrong.copyWith(color: c.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttonBase.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.soft : c.ink,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.ink2 : c.paper,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonBase.copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.ink2 : c.ink,
        ),
        side: WidgetStateProperty.resolveWith(
          (s) => BorderSide(
            color: s.contains(WidgetState.disabled) ? c.ink3 : c.ink,
          ),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonBase.copyWith(
        minimumSize: const WidgetStatePropertyAll(
          Size(MilaSizes.touch, MilaSizes.touch),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.ink2 : c.ink,
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: c.ink,
        minimumSize: const Size(MilaSizes.touch, MilaSizes.touch),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 10),
      border: underline(c.fieldLine),
      enabledBorder: underline(c.fieldLine),
      disabledBorder: underline(c.hairline),
      focusedBorder: underline(c.ink, 2),
      errorBorder: underline(c.danger),
      focusedErrorBorder: underline(c.danger, 2),
      hintStyle: MilaType.input.copyWith(color: c.ink2),
      labelStyle: MilaType.label.copyWith(color: c.ink2),
      errorStyle: MilaType.small.copyWith(color: c.danger),
      helperStyle: MilaType.small.copyWith(color: c.ink2),
      errorMaxLines: 4,
      helperMaxLines: 4,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.ink,
      selectionColor: c.accent.withValues(alpha: 0.28),
      selectionHandleColor: c.ink,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: MilaSizes.progress,
      activeTrackColor: c.ink,
      inactiveTrackColor: c.hairline,
      thumbColor: c.ink,
      overlayColor: c.ink.withValues(alpha: 0.08),
      // Steps are felt, not drawn: the line stays plain.
      tickMarkShape: SliderTickMarkShape.noTickMark,
      rangeTickMarkShape: const RoundRangeSliderTickMarkShape(
        tickMarkRadius: 0,
      ),
      valueIndicatorColor: c.ink,
      valueIndicatorTextStyle: MilaType.label.copyWith(color: c.paper),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.ink),
    dialogTheme: DialogThemeData(
      backgroundColor: c.paper,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: MilaBorders.sheet),
      titleTextStyle: MilaType.title.copyWith(color: c.ink),
      contentTextStyle: MilaType.body.copyWith(color: c.ink),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.paper,
      modalBarrierColor: MilaScrimTokens.barrier,
      elevation: 0,
      modalElevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: MilaBorders.sheetTop),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.ink,
      elevation: 0,
      contentTextStyle: MilaType.body.copyWith(color: c.paper, fontSize: 14),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: c.ink, borderRadius: MilaBorders.thumb),
      textStyle: MilaType.label.copyWith(color: c.paper),
    ),
  );
}
