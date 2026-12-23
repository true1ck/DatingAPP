/// Merges `lib/l10n/parts/*_en.arb` into the git-ignored `lib/l10n/app_en.arb`,
/// so that no two features edit the same file. Run from `apps/mobile`.
library;

import 'dart:convert';
import 'dart:io';

void main() {
  final parts =
      Directory('lib/l10n/parts')
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('_en.arb'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final merged = <String, Object?>{'@@locale': 'en'};
  final owners = <String, String>{};
  for (final part in parts) {
    final name = part.uri.pathSegments.last;
    final entries = jsonDecode(part.readAsStringSync()) as Map<String, Object?>;
    for (final MapEntry(:key, :value) in entries.entries) {
      if (key == '@@locale') continue;
      if (merged.containsKey(key)) {
        stderr.writeln('"$key" is in both ${owners[key]} and $name.');
        exit(1);
      }
      merged[key] = value;
      owners[key] = name;
    }
  }
  File('lib/l10n/app_en.arb').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(merged)}\n',
  );
}
