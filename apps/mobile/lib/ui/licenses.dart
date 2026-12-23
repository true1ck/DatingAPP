import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mila/ui/tokens/palette.g.dart';

const Map<String, String> _licenses = {
  MilaFontFamilies.serif: 'assets/fonts/OFL-InstrumentSerif.txt',
  MilaFontFamilies.sans: 'assets/fonts/OFL-Geist.txt',
};

bool _registered = false;

/// Adds the licences of the bundled fonts to the licences page. Safe to call
/// more than once.
void registerMilaLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    for (final MapEntry(key: family, value: asset) in _licenses.entries) {
      yield LicenseEntryWithLineBreaks([
        family,
      ], await rootBundle.loadString(asset));
    }
  });
}
