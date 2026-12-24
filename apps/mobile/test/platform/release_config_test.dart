/// Keeps the native settings in step with the Dart code and with each other.
/// The builds that read them run only in GitHub Actions.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/links.dart';

String _read(String path) => File(path).readAsStringSync();

Iterable<String> _values(String source, String attribute) =>
    RegExp('$attribute="([^"]*)"')
        .allMatches(source)
        .map((match) => match.group(1)!);

void main() {
  final manifest = _read('android/app/src/main/AndroidManifest.xml');
  final plist = _read('ios/Runner/Info.plist');

  test('every link path Android claims is one the app opens', () {
    const id = '00000000-0000-4000-8000-000000000004';
    final paths = [
      // Invite codes are short; introductions and dates have ids.
      for (final prefix in _values(manifest, 'android:pathPrefix'))
        if (const {'/i/', '/p/', '/e/'}.contains(prefix))
          '${prefix}ABC123'
        else
          '$prefix$id',
      ..._values(manifest, 'android:path'),
    ];
    expect(paths, hasLength(6));
    for (final path in paths) {
      final location = locationForLink(
        Uri.parse('https://site.test$path'),
        linkHost: 'site.test',
      );
      expect(location, isNotNull, reason: path);
    }
  });

  test('both platforms take the mila scheme and leave links to app_links', () {
    expect(manifest, contains('android:scheme="mila"'));
    expect(manifest, contains('"flutter_deeplinking_enabled"'));
    expect(plist, contains('<string>mila</string>'));
    expect(plist, contains('<key>FlutterDeepLinkingEnabled</key>\n\t<false/>'));
  });

  test('Android declares what reminders need and nothing it must not', () {
    final permissions = [
      for (final match in RegExp(
        '<uses-permission android:name="([^"]+)"(?![^>]*tools:node="remove")',
      ).allMatches(manifest))
        match.group(1)!.split('.').last,
    ];
    expect(permissions, [
      'INTERNET',
      'POST_NOTIFICATIONS',
      'CAMERA',
      'VIBRATE',
      'RECEIVE_BOOT_COMPLETED',
    ]);
    expect(manifest, contains('ScheduledNotificationBootReceiver'));
    expect(manifest, contains('android.intent.action.BOOT_COMPLETED'));
    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, isNot(contains('usesCleartextTraffic')));
  });

  test('the app switcher shows no other member, and screenshots work', () {
    // Native code, built only in GitHub Actions: what can be read is checked.
    final activity = _read(
      'android/app/src/main/kotlin/app/mila/MainActivity.kt',
    );
    expect(activity, contains('VERSION_CODES.TIRAMISU'));
    expect(activity, contains('setRecentsScreenshotEnabled(false)'));
    expect(activity, isNot(contains('FLAG_SECURE')));
    final delegate = _read('ios/Runner/AppDelegate.swift');
    for (final part in [
      'UIScene.willDeactivateNotification',
      'UIScene.didActivateNotification',
      '#selector(coverScene',
      '#selector(uncoverScene',
      'UIStoryboard(name: "LaunchScreen"',
    ]) {
      expect(delegate, contains(part));
    }
  });

  test('the names the native side looks up exist', () {
    final dart = _read('lib/core/platform/platform_io.dart');
    final channel = RegExp(
      r'default_notification_channel_id"\s+android:value="([^"]+)"',
    ).firstMatch(manifest)!.group(1)!;
    expect(dart, contains("AndroidNotificationChannel('$channel'"));
    expect(dart, contains("AndroidInitializationSettings('ic_stat_mila')"));
    expect(
      File('android/app/src/main/res/drawable/ic_stat_mila.xml').existsSync(),
      isTrue,
    );
    expect(File('assets/brand/welcome.webp').existsSync(), isTrue);
  });

  test('iOS says why it uses the camera and the library', () {
    expect(plist, contains('NSCameraUsageDescription'));
    expect(plist, contains('NSPhotoLibraryUsageDescription'));
    final project = _read('ios/Runner.xcodeproj/project.pbxproj');
    expect(project, contains('PrivacyInfo.xcprivacy in Resources'));
    expect(
      project,
      contains(r'PRODUCT_BUNDLE_IDENTIFIER = "$(MILA_BUNDLE_ID)"'),
    );
  });
}
