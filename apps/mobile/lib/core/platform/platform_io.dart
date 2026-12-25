/// Phone implementations.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_links/app_links.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart' show BuildContext;
import 'package:mila/core/env.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/domain/payment.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:sembast/sembast_io.dart';
import 'package:smart_auth/smart_auth.dart';
import 'package:timezone/timezone.dart' as tz;

/// One-time plugin setup.
void configurePlatform() {
  final picker = ImagePickerPlatform.instance;
  // The Android photo picker needs no permission to read the library.
  if (picker is ImagePickerAndroid) picker.useAndroidPhotoPicker = true;
}

/// Tells [press] of every press. Nothing is taken away here: on a phone the
/// app's own hit test does that.
void Function() listenForPresses(bool Function(Offset at) press) {
  void hear(PointerEvent event) {
    if (event is PointerDownEvent) press(event.position);
  }

  GestureBinding.instance.pointerRouter.addGlobalRoute(hear);
  return () => GestureBinding.instance.pointerRouter.removeGlobalRoute(hear);
}

Future<Database> openCacheDatabase(String name, {SembastCodec? codec}) async {
  final directory = await getApplicationSupportDirectory();
  return await databaseFactoryIo.openDatabase(
    p.join(directory.path, name),
    codec: codec,
  );
}

Future<void> deleteCacheDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  await databaseFactoryIo.deleteDatabase(p.join(directory.path, name));
}

/// Cached messages are kept on phones only.
const cachesMessages = true;

final _notifications = FlutterLocalNotificationsPlugin();

const _channels = [
  // The server's pushes, which name no channel (see the Android manifest).
  AndroidNotificationChannel('updates', 'Updates', importance: Importance.high),
  AndroidNotificationChannel('introductions', 'Introductions'),
  AndroidNotificationChannel('dates', 'Dates', importance: Importance.high),
  AndroidNotificationChannel('safety', 'Safety', importance: Importance.max),
  AndroidNotificationChannel('messages', 'Messages'),
  AndroidNotificationChannel('events', 'Events'),
];

AndroidFlutterLocalNotificationsPlugin? _androidNotifications() =>
    _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

Future<void> _createChannels() async {
  for (final channel in _channels) {
    await _androidNotifications()?.createNotificationChannel(channel);
  }
}

PushService createPushService(Env env) {
  final platform = Platform.isIOS ? 'ios' : 'android';
  final apiKey = Platform.isIOS
      ? env.firebaseIosApiKey
      : env.firebaseAndroidApiKey;
  final appId = Platform.isIOS
      ? env.firebaseIosAppId
      : env.firebaseAndroidAppId;
  if (!env.hasFirebase || apiKey.isEmpty || appId.isEmpty) {
    return RemindersOnlyPush(platform);
  }
  return FirebasePush(
    platform,
    FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: env.firebaseSenderId,
      projectId: env.firebaseProjectId,
    ),
  );
}

/// A phone build without Firebase settings. Nothing is pushed, but the
/// reminders the phone schedules itself, the safety check-in among them, still
/// need the system's permission.
final class RemindersOnlyPush implements PushService {
  new(this.platform);

  @override
  final String platform;

  /// The system does not say whether it has asked before, so a refusal is
  /// remembered for this run of the app.
  bool _refused = false;

  @override
  bool get available => false;

  @override
  Future<void> init() async {}

  @override
  Future<PushPermission> permission() async {
    final android = _androidNotifications();
    if (android != null) {
      return _status(await android.areNotificationsEnabled());
    }
    final ios = _notifications
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios == null) return PushPermission.unavailable;
    return _status((await ios.checkPermissions())?.isEnabled);
  }

  @override
  Future<PushPermission> requestPermission() async {
    final android = _androidNotifications();
    final ios = _notifications
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (android == null && ios == null) return PushPermission.unavailable;
    final granted = android != null
        ? await android.requestNotificationsPermission()
        : await ios!.requestPermissions(alert: true, badge: true, sound: true);
    _refused = granted != true;
    return _status(granted);
  }

  PushPermission _status(bool? allowed) => switch (allowed) {
    true => PushPermission.granted,
    _ when _refused => PushPermission.denied,
    _ => PushPermission.notAsked,
  };

  @override
  Future<String?> token() async => null;

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Stream<PushMessage> get received => const Stream.empty();

  @override
  Stream<PushMessage> get opened => const Stream.empty();
}

final class FirebasePush implements PushService {
  new(this.platform, this._options);

  final FirebaseOptions _options;
  Future<void>? _ready;

  @override
  final String platform;

  @override
  bool get available => true;

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  @override
  Future<void> init() => _ready ??= _start();

  Future<void> _start() async {
    await Firebase.initializeApp(options: _options);
    await _createChannels();
  }

  @override
  Future<PushPermission> permission() async {
    await init();
    final settings = await _messaging.getNotificationSettings();
    return _status(settings.authorizationStatus);
  }

  @override
  Future<PushPermission> requestPermission() async {
    await init();
    final settings = await _messaging.requestPermission();
    return _status(settings.authorizationStatus);
  }

  static PushPermission _status(AuthorizationStatus status) => switch (status) {
    AuthorizationStatus.authorized ||
    AuthorizationStatus.provisional => PushPermission.granted,
    AuthorizationStatus.notDetermined => PushPermission.notAsked,
    _ => PushPermission.denied,
  };

  @override
  Future<String?> token() async {
    try {
      await init();
      // The server sends to registration tokens; the newer call gives an
      // installation id instead.
      // ignore: deprecated_member_use
      return await _messaging.getToken();
    } on Exception catch (error) {
      // No Play services, or APNs not ready yet.
      logError('push token unavailable', error);
      return null;
    }
  }

  @override
  Stream<String> get tokenRefreshes async* {
    await init();
    // ignore: deprecated_member_use, see [token].
    yield* _messaging.onTokenRefresh;
  }

  @override
  Stream<PushMessage> get received async* {
    await init();
    yield* FirebaseMessaging.onMessage.map(_message);
  }

  @override
  Stream<PushMessage> get opened async* {
    await init();
    final first = await _messaging.getInitialMessage();
    if (first != null) yield _message(first);
    yield* FirebaseMessaging.onMessageOpenedApp.map(_message);
  }

  static PushMessage _message(RemoteMessage message) => PushMessage(
    kind: message.data['kind'] as String? ?? '',
    route: message.data['route'] as String?,
    notificationId: message.data['notification_id'] as String?,
    title: message.notification?.title ?? '',
    body: message.notification?.body ?? '',
  );
}

LocalReminders createLocalReminders() => PluginReminders();

/// Inexact alarms, so no exact-alarm permission is asked for.
final class PluginReminders implements LocalReminders {
  Future<void>? _ready;

  @override
  Future<void> init(void Function(String route) onOpen) =>
      _ready ??= _start(onOpen);

  Future<void> _start(void Function(String route) onOpen) async {
    await _notifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_mila'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final route = response.payload;
        if (route != null) onOpen(route);
      },
    );
    await _createChannels();
    final launch = await _notifications.getNotificationAppLaunchDetails();
    final route = launch?.notificationResponse?.payload;
    if ((launch?.didNotificationLaunchApp ?? false) && route != null) {
      onOpen(route);
    }
  }

  @override
  Future<void> replaceAll(List<Reminder> reminders) async {
    // Pending only: notifications already shown stay.
    await _notifications.cancelAllPendingNotifications();
    for (final reminder in reminders) {
      final channel = _channels.firstWhere((c) => c.id == reminder.channel);
      await _notifications.zonedSchedule(
        // Android replaces by (tag, id); the server's tagged push uses id 0.
        id: reminder.tag == null ? reminder.key.hashCode & 0x7fffffff : 0,
        scheduledDate: tz.TZDateTime.from(reminder.at, tz.UTC),
        title: reminder.title,
        body: reminder.body,
        payload: reminder.route,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel.id,
            channel.name,
            importance: channel.importance,
            tag: reminder.tag,
          ),
          iOS: DarwinNotificationDetails(threadIdentifier: reminder.tag),
        ),
      );
    }
  }
}

PaymentSheet createPaymentSheet() => const RazorpaySheet();

final class RazorpaySheet implements PaymentSheet {
  const new();

  @override
  Future<CheckoutResult> open(PaymentOrder order) async {
    final razorpay = Razorpay();
    final done = Completer<CheckoutResult>();
    void finish(CheckoutResult result) {
      if (!done.isCompleted) done.complete(result);
    }

    razorpay
      ..on(
        Razorpay.EVENT_PAYMENT_SUCCESS,
        (PaymentSuccessResponse _) =>
            finish(const CheckoutResult(CheckoutOutcome.finished)),
      )
      ..on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse failure) {
        finish(
          failure.code == Razorpay.PAYMENT_CANCELLED
              ? const CheckoutResult(CheckoutOutcome.dismissed)
              : CheckoutResult(CheckoutOutcome.failed, failure.message),
        );
      })
      ..on(
        Razorpay.EVENT_EXTERNAL_WALLET,
        (ExternalWalletResponse _) =>
            finish(const CheckoutResult(CheckoutOutcome.finished)),
      );
    try {
      razorpay.open({
        'key': order.keyId,
        'order_id': order.orderId,
        'amount': order.amountPaise,
        'currency': order.currency,
        'name': order.name,
        'description': order.description,
        'prefill': {
          'contact': order.prefillContact,
          'email': ?order.prefillEmail,
        },
      });
      return await done.future;
    } finally {
      razorpay.clear();
    }
  }
}

/// A picked or captured picture's bytes. The plugin leaves it in a temporary
/// file of its own, which goes once read: no copy of a face is left behind.
Future<Uint8List> takeBytes(XFile file) async {
  try {
    return await file.readAsBytes();
  } finally {
    try {
      await File(file.path).delete();
    } on FileSystemException catch (error) {
      logError('temporary picture kept', error);
    }
  }
}

void Function(int steps)? get browserBack => null;

SelfieCamera createSelfieCamera() => const SystemSelfieCamera();

/// The system camera, front lens. The gallery is never offered.
final class SystemSelfieCamera implements SelfieCamera {
  const new();

  @override
  Future<Uint8List?> capture(BuildContext context, SelfieLabels labels) async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        requestFullMetadata: false,
      );
      return file == null ? null : await takeBytes(file);
    } on Exception catch (error) {
      logError('camera unavailable', error);
      throw const CameraUnavailable();
    }
  }
}

PhotoEncoder createPhotoEncoder() => const NativePhotoEncoder();

/// The platform's codecs, which read HEIC too.
final class NativePhotoEncoder implements PhotoEncoder {
  const new();

  @override
  Future<Uint8List> toJpeg(
    Uint8List bytes, {
    required int shortSide,
    int quality = 85,
  }) async {
    try {
      final jpeg = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: shortSide,
        minHeight: shortSide,
        quality: quality,
      );
      if (jpeg.isEmpty) throw const UnsupportedImage();
      return jpeg;
    } on Object {
      // The plugin reports some unreadable files as errors, not exceptions.
      throw const UnsupportedImage();
    }
  }
}

SmsCode createSmsCode() =>
    Platform.isAndroid ? const AndroidSmsCode() : const NoSmsCode();

/// Android's SMS User Consent sheet. iOS fills the field by itself.
final class AndroidSmsCode implements SmsCode {
  const new();

  @override
  Future<String?> listen() async {
    final result = await SmartAuth.instance.getSmsWithUserConsentApi();
    return result.data?.code;
  }

  @override
  Future<void> stop() => SmartAuth.instance.removeUserConsentApiListener();
}

final class NoSmsCode implements SmsCode {
  const new();

  @override
  Future<String?> listen() async => null;

  @override
  Future<void> stop() async {}
}

LinkSource createLinkSource() => PluginLinkSource();

final class PluginLinkSource implements LinkSource {
  @override
  Stream<Uri> get links => AppLinks().uriLinkStream;
}
