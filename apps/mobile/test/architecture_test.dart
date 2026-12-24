/// The rules that keep features independent. Reads the sources and fails the
/// build when one is broken.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

List<File> _dartFiles(String root) => [
  for (final entry in Directory(root).listSync(recursive: true))
    if (entry is File &&
        entry.path.endsWith('.dart') &&
        !entry.path.startsWith('lib/l10n/'))
      entry,
]..sort((a, b) => a.path.compareTo(b.path));

final _import = RegExp(
  r'''^(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

List<String> _imports(File file) => [
  for (final match in _import.allMatches(file.readAsStringSync()))
    match.group(1)!,
];

/// `file: what` for every match of [pattern] outside comment lines.
List<String> _matches(Iterable<File> files, RegExp pattern) => [
  for (final file in files)
    for (final line in file.readAsLinesSync())
      if (!line.trimLeft().startsWith('//') && pattern.hasMatch(line))
        '${file.path}: ${line.trim()}',
];

void main() {
  final lib = _dartFiles('lib');
  final features = [
    for (final file in lib)
      if (file.path.startsWith('lib/features/')) file,
  ];

  test('a feature imports no other feature, and no app code but links', () {
    final broken = <String>[];
    for (final file in features) {
      final own = file.path.split('/')[2];
      for (final uri in _imports(file)) {
        if (!uri.startsWith('package:mila/')) {
          if (!uri.startsWith('package:') && !uri.startsWith('dart:')) {
            broken.add('${file.path}: relative import $uri');
          }
          continue;
        }
        final allowed =
            uri.startsWith('package:mila/features/$own/') ||
            uri == 'package:mila/app/links.dart' ||
            const [
              'core/',
              'domain/',
              'data/',
              'ui/',
              'l10n/',
            ].any((part) => uri.startsWith('package:mila/$part'));
        if (!allowed) broken.add('${file.path}: $uri');
      }
    }
    expect(broken, isEmpty);
  });

  test('only repositories and the client setup know Supabase', () {
    final broken = <String>[];
    for (final file in lib) {
      final repository = RegExp('^lib/features/[a-z_]+/data/')
          .hasMatch(file.path);
      for (final uri in _imports(file)) {
        final supabase =
            uri.startsWith('package:supabase') ||
            uri.startsWith('package:postgrest') ||
            uri.startsWith('package:gotrue');
        if (!supabase) continue;
        final allowed =
            file.path == 'lib/core/supabase.dart' ||
            (uri == 'package:supabase/supabase.dart' &&
                (repository || file.path == 'lib/core/rpc.dart'));
        if (!allowed) broken.add('${file.path}: $uri');
      }
    }
    expect(broken, isEmpty);
  });

  test('screens reach the server through the interfaces only', () {
    final broken = <String>[];
    for (final file in features) {
      if (file.path.contains('/data/')) continue;
      for (final uri in _imports(file)) {
        if (uri.contains('/data/supabase_') || uri.endsWith('core/rpc.dart')) {
          broken.add('${file.path}: $uri');
        }
      }
    }
    expect(broken, isEmpty);
  });

  test('models and interfaces depend on nothing but models', () {
    final broken = <String>[];
    for (final file in lib) {
      final domain = file.path.startsWith('lib/domain/');
      final contract = file.path.startsWith('lib/data/contracts/');
      if (!domain && !contract) continue;
      for (final uri in _imports(file)) {
        final allowed =
            uri.startsWith('dart:') ||
            uri.startsWith('package:mila/domain/') ||
            !uri.contains(':') ||
            uri == 'package:meta/meta.dart' ||
            uri == 'package:collection/collection.dart';
        if (!allowed) broken.add('${file.path}: $uri');
      }
    }
    expect(broken, isEmpty);
  });

  test('no stand-in data or unfinished code ships', () {
    // `fake` alone is a report category, so only class-like names count.
    final words = RegExp(
      r'\b(Fake[A-Z]|[Mm]ock|[Ss]ample|[Ll]orem)|UnimplementedError|\bTODO\b',
    );
    expect(_matches(lib, words), isEmpty);
  });

  test('no package ships fonts the app does not draw with', () {
    // A package's fonts are downloaded at start-up on the web whether or not
    // anything uses them.
    final config =
        jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
            as Map;
    final roots = {
      for (final package in config['packages'] as List)
        (package as Map)['name'] as String: package['rootUri'] as String,
    };
    final declared = RegExp(r'^dependencies:\n((?:[ \n].*\n)+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())!
        .group(1)!;
    final unused = <String>[
      for (final match in RegExp(
        '^  ([a-z0-9_]+):',
        multiLine: true,
      ).allMatches(declared))
        if (roots[match.group(1)] case final root?)
          if (root.startsWith('file:') &&
              File.fromUri(Uri.parse('$root/pubspec.yaml'))
                  .readAsStringSync()
                  .contains(RegExp(r'^  fonts:', multiLine: true)) &&
              !lib.any(
                (file) => _imports(file).any(
                  (uri) => uri.startsWith('package:${match.group(1)}/'),
                ),
              ))
            match.group(1)!,
    ];
    expect(unused, isEmpty);
  });

  test('colours and fonts come from the tokens', () {
    // Until the generated tokens exist the theme is written by hand.
    final generated = Directory('lib/ui/tokens').existsSync();
    final files = lib.where(
      (file) =>
          !file.path.startsWith('lib/ui/tokens/') &&
          (generated || file.path != 'lib/ui/theme.dart'),
    );
    expect(_matches(files, RegExp(r'\bColor\(0x|\bfontFamily:')), isEmpty);
  });

  test('screens take their words from the ARB files', () {
    final screens = features.where(
      (file) => file.path.contains('/presentation/'),
    );
    expect(_matches(screens, RegExp(r'''\bText\(\s*['"]''')), isEmpty);
  });

  test('each ARB part keeps to its own keys', () {
    final broken = <String>[];
    final parts = Directory('lib/l10n/parts')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('_en.arb'))
        .toList();
    expect(parts, isNotEmpty);
    for (final file in parts) {
      final name = file.uri.pathSegments.last.replaceAll('_en.arb', '');
      // `profile_builder` owns the keys that start with `profileBuilder`.
      final prefix = name.replaceAllMapped(
        RegExp('_([a-z])'),
        (match) => match.group(1)!.toUpperCase(),
      );
      final entries = jsonDecode(file.readAsStringSync()) as Map;
      for (final key in entries.keys.cast<String>()) {
        if (key.startsWith('@')) continue;
        if (!key.startsWith(prefix)) broken.add('${file.path}: $key');
      }
    }
    expect(broken, isEmpty);
  });

  test('every feature has its routes and its ARB part', () {
    for (final directory in Directory(
      'lib/features',
    ).listSync().whereType<Directory>()) {
      final name = directory.path.split('/').last;
      // `system` owns the app's own screens, `report` covers safety.
      expect(
        File('${directory.path}/routes.dart').existsSync(),
        isTrue,
        reason: '$name needs routes.dart',
      );
      expect(
        File('lib/l10n/parts/${name}_en.arb').existsSync(),
        isTrue,
        reason: '$name needs lib/l10n/parts/${name}_en.arb',
      );
    }
  });
}
