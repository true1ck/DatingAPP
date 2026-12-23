import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/palette.g.dart';

/// Version 3 type: a display serif for names, headlines and prompt answers,
/// Geist for everything else. Line heights are spread evenly above and below,
/// as in the prototype. Colours are applied by the component or theme.
@immutable
class MilaTypeScale {
  const new({
    required this.displayXL,
    required this.display,
    required this.headline,
  });

  /// Names on photos and the welcome promise.
  final TextStyle displayXL;

  /// Page titles such as "Events" and "It's mutual."
  final TextStyle display;

  /// Screen headings and questions.
  final TextStyle headline;

  /// Sheet titles and large choices.
  TextStyle get title => MilaType.title;
  TextStyle get promptAnswer => MilaType.promptAnswer;
  TextStyle get whyYouTwo => MilaType.whyYouTwo;
  TextStyle get aside => MilaType.aside;
  TextStyle get age => MilaType.age;
  TextStyle get wordmark => MilaType.wordmark;
  TextStyle get yes => MilaType.yes;
  TextStyle get input => MilaType.input;
  TextStyle get inputLarge => MilaType.inputLarge;
  TextStyle get body => MilaType.body;
  TextStyle get bodyStrong => MilaType.bodyStrong;
  TextStyle get small => MilaType.small;
  TextStyle get label => MilaType.label;
  TextStyle get button => MilaType.button;
  TextStyle get tab => MilaType.tab;

  /// Phones from 360 wide and at least 640 tall.
  static const MilaTypeScale regular = MilaTypeScale(
    displayXL: MilaType.displayXL,
    display: MilaType.display,
    headline: MilaType.headline,
  );

  /// Narrow or short windows.
  static const MilaTypeScale compact = MilaTypeScale(
    displayXL: MilaType.displayXLCompact,
    display: MilaType.displayCompact,
    headline: MilaType.headlineCompact,
  );
}

abstract final class MilaType {
  static const String _serif = MilaFontFamilies.serif;
  static const String _sans = MilaFontFamilies.sans;

  /// The serif has no rupee sign, so Geist supplies it.
  static const List<String> _serifFallback = [_sans];

  static const TextStyle _serifBase = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle _sansBase = TextStyle(
    fontFamily: _sans,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static const TextStyle displayXL = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 56,
    height: 0.96,
    letterSpacing: -0.8,
  );

  static const TextStyle displayXLCompact = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 44,
    height: 0.98,
    letterSpacing: -0.6,
  );

  static const TextStyle display = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 46,
    height: 1,
    letterSpacing: -0.7,
  );

  static const TextStyle displayCompact = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 38,
    height: 1.02,
    letterSpacing: -0.5,
  );

  static const TextStyle headline = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 38,
    height: 1.05,
    letterSpacing: -0.4,
  );

  static const TextStyle headlineCompact = TextStyle(
    fontFamily: _serif,
    fontFamilyFallback: _serifFallback,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
    fontSize: 32,
    height: 1.08,
    letterSpacing: -0.3,
  );

  static final TextStyle title = _serifBase.copyWith(fontSize: 28, height: 1.1);
  static final TextStyle promptAnswer = _serifBase.copyWith(
    fontSize: 32,
    height: 1.1,
  );
  static final TextStyle whyYouTwo = _serifBase.copyWith(
    fontSize: 25,
    height: 1.24,
    fontStyle: FontStyle.italic,
  );
  static final TextStyle aside = _serifBase.copyWith(
    fontSize: 21,
    height: 1.28,
    fontStyle: FontStyle.italic,
  );
  static final TextStyle age = _serifBase.copyWith(fontSize: 33, height: 1);
  static final TextStyle wordmark = _serifBase.copyWith(
    fontSize: 30,
    height: 1,
    fontStyle: FontStyle.italic,
  );
  static final TextStyle yes = _serifBase.copyWith(
    fontSize: 24,
    height: 1.1,
    fontStyle: FontStyle.italic,
  );

  /// Base for large serif numbers; the size is chosen by the caller.
  static final TextStyle numeral = _serifBase.copyWith(
    height: 1,
    letterSpacing: -1,
  );

  static final TextStyle input = _sansBase.copyWith(fontSize: 17, height: 1.53);
  static final TextStyle inputLarge = _sansBase.copyWith(
    fontSize: 26,
    height: 1.3,
  );
  static final TextStyle body = _sansBase.copyWith(fontSize: 15, height: 1.47);
  static final TextStyle bodyStrong = _sansBase.copyWith(
    fontSize: 15.5,
    height: 1.4,
    fontWeight: FontWeight.w500,
  );
  static final TextStyle small = _sansBase.copyWith(fontSize: 13, height: 1.45);
  static final TextStyle label = _sansBase.copyWith(
    fontSize: 12.5,
    height: 1.4,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.1,
  );
  static final TextStyle button = _sansBase.copyWith(
    fontSize: 16,
    height: 1.25,
    fontWeight: FontWeight.w500,
  );
  static final TextStyle tab = _sansBase.copyWith(
    fontSize: 11,
    height: 1.25,
    fontWeight: FontWeight.w500,
  );

  /// The Material text theme, so stock widgets use the same faces.
  static TextTheme textTheme(Color ink, Color ink2) => TextTheme(
    displayLarge: displayXL.copyWith(color: ink),
    displayMedium: display.copyWith(color: ink),
    displaySmall: headline.copyWith(color: ink),
    headlineLarge: headline.copyWith(color: ink),
    headlineMedium: title.copyWith(color: ink),
    headlineSmall: title.copyWith(color: ink, fontSize: 24),
    titleLarge: title.copyWith(color: ink),
    titleMedium: bodyStrong.copyWith(color: ink),
    titleSmall: button.copyWith(color: ink, fontSize: 14),
    bodyLarge: input.copyWith(color: ink),
    bodyMedium: body.copyWith(color: ink),
    bodySmall: small.copyWith(color: ink2),
    labelLarge: button.copyWith(color: ink),
    labelMedium: label.copyWith(color: ink2),
    labelSmall: tab.copyWith(color: ink2),
  );
}
