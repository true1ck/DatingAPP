/// Holds what is in `store/` to what the two app stores accept, and the iOS
/// privacy manifest to the answers given to Apple.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

Uint8List _bytes(String path) => File(path).readAsBytesSync();

/// Width, height and colour type of a PNG, from its header.
(int, int, int) _png(String path) {
  final header = ByteData.sublistView(_bytes(path), 0, 26);
  return (header.getUint32(16), header.getUint32(20), header.getUint8(25));
}

/// Width and height of a JPEG, from its frame header. A JPEG has no alpha.
(int, int) _jpeg(String path) {
  final data = ByteData.sublistView(_bytes(path));
  expect(data.getUint16(0), 0xFFD8, reason: '$path is not a JPEG');
  var at = 2;
  while (at < data.lengthInBytes) {
    final marker = data.getUint16(at);
    if (marker >= 0xFFC0 && marker <= 0xFFC3) {
      return (data.getUint16(at + 7), data.getUint16(at + 5));
    }
    at += 2 + data.getUint16(at + 2);
  }
  throw StateError('$path has no frame');
}

void main() {
  test('every listing text is within what its store takes', () {
    const limits = {
      'play/title': 30,
      'play/short-description': 80,
      'play/full-description': 4000,
      'play/release-notes': 500,
      'apple/name': 30,
      'apple/subtitle': 30,
      'apple/promotional-text': 170,
      'apple/description': 4000,
      'apple/release-notes': 4000,
    };
    for (final MapEntry(key: name, value: limit) in limits.entries) {
      final text = _read('store/listing/$name.txt').trim();
      expect(text, isNotEmpty, reason: name);
      expect(text.runes.length, lessThanOrEqualTo(limit), reason: name);
    }
    // Apple counts the keywords in bytes.
    final keywords = _read('store/listing/apple/keywords.txt').trim();
    expect(utf8.encode(keywords).length, lessThanOrEqualTo(100));
    expect(keywords, isNot(contains(', ')));
  });

  test('every store has its screenshots, at its sizes', () {
    const sizes = {
      'play/phone': (1080, 1920),
      'play/tablet-7': (1224, 2176),
      'play/tablet-10': (1620, 2880),
      'apple/iphone-6.9': (1320, 2868),
      'apple/iphone-6.3': (1206, 2622),
      'apple/ipad-13': (2064, 2752),
      'apple/iphone-duo-outer': (1398, 2034),
      'apple/iphone-duo-inner': (2007, 2853),
    };
    final captions = jsonDecode(
      _read('store/listing/captions.json'),
    ) as Map<String, Object?>;
    // Google Play takes up to eight a device, Apple ten.
    expect(captions.length, inInclusiveRange(4, 8));
    for (final MapEntry(key: folder, value: size) in sizes.entries) {
      final files = Directory('store/screenshots/$folder')
          .listSync()
          .map((file) => file.uri.pathSegments.last)
          .toList();
      expect(
        files,
        unorderedEquals(captions.keys.map((name) => '$name.jpg')),
        reason: folder,
      );
      for (final file in files) {
        final path = 'store/screenshots/$folder/$file';
        expect(_jpeg(path), size, reason: path);
        expect(File(path).lengthSync(), lessThan(8 * 1024 * 1024));
      }
    }
  });

  test('the icon and the feature graphic are what Google Play asks for', () {
    // Colour type 6 has an alpha channel, 2 has none.
    const icon = 'store/graphics/play-icon-512.png';
    expect(_png(icon), (512, 512, 6));
    expect(File(icon).lengthSync(), lessThan(1024 * 1024));
    expect(_png('store/graphics/play-feature-graphic.png'), (1024, 500, 2));
  });

  test('the privacy manifest says what Apple is told', () {
    const purposes = {
      'App Functionality': 'AppFunctionality',
      'Product Personalization': 'ProductPersonalization',
      'Analytics': 'Analytics',
    };
    // Rows of the table: category, type, manifest key, linked, purposes.
    final answered = {
      for (final line in _read(
        'store/declarations/apple-app-privacy.md',
      ).split('\n'))
        if (line.split('|').map((cell) => cell.trim()).toList() case [
          '',
          _,
          _,
          final key,
          final linked && ('Yes' || 'No'),
          final used,
          '',
        ])
          key.replaceAll('`', ''): (
            linked == 'Yes',
            {for (final name in used.split(', ')) purposes[name]!},
          ),
    };
    final manifest = _read('ios/Runner/PrivacyInfo.xcprivacy');
    final declared = {
      for (final match in RegExp(
        r'<key>NSPrivacyCollectedDataType</key>\s*'
        r'<string>NSPrivacyCollectedDataType(\w+)</string>\s*'
        r'<key>NSPrivacyCollectedDataTypeLinked</key>\s*<(true|false)/>\s*'
        r'<key>NSPrivacyCollectedDataTypeTracking</key>\s*<false/>\s*'
        r'<key>NSPrivacyCollectedDataTypePurposes</key>\s*<array>(.*?)</array>',
        dotAll: true,
      ).allMatches(manifest))
        match.group(1)!: (
          match.group(2) == 'true',
          {
            for (final purpose in RegExp(
              r'NSPrivacyCollectedDataTypePurpose(\w+)',
            ).allMatches(match.group(3)!))
              purpose.group(1)!,
          },
        ),
    };
    expect(answered, isNotEmpty);
    expect(declared.keys, unorderedEquals(answered.keys));
    for (final MapEntry(key: type, value: (linked, used)) in declared.entries) {
      expect(linked, answered[type]!.$1, reason: type);
      expect(used, answered[type]!.$2, reason: type);
    }
  });
}
