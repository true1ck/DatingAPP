import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/core/platform/platform_io.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  // What the phone answers.
  var enabled = false;
  var grant = false;

  setUp(() {
    enabled = false;
    grant = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      switch (call.method) {
        case 'areNotificationsEnabled':
          return enabled;
        case 'requestNotificationsPermission':
          return enabled = grant;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  PushService withoutFirebase() => createPushService(
    const Env(name: 'dev', supabaseUrl: '', supabaseKey: ''),
  );

  test('a build without Firebase can still ask for reminders', () async {
    final push = withoutFirebase();
    expect(push.available, isFalse);
    expect(await push.permission(), PushPermission.notAsked);

    grant = true;
    expect(await push.requestPermission(), PushPermission.granted);
    expect(await push.permission(), PushPermission.granted);
    expect(await push.token(), isNull);
  });

  test('a refusal is reported as one', () async {
    final push = withoutFirebase();
    expect(await push.requestPermission(), PushPermission.denied);
    expect(await push.permission(), PushPermission.denied);
  });
}
