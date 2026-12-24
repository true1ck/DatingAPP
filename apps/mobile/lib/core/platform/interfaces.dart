/// Everything that differs between phone and browser, or that a test must be
/// able to replace.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart' show BuildContext;
import 'package:mila/domain/payment.dart';

abstract interface class SecureStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

enum PushPermission { granted, denied, notAsked, unavailable }

final class PushMessage {
  const new({
    required this.kind,
    this.route,
    this.notificationId,
    this.title = '',
    this.body = '',
  });

  final String kind;
  final String? route;
  final String? notificationId;
  final String title;
  final String body;
}

abstract interface class PushService {
  /// False in browsers and in builds without Firebase settings.
  bool get available;

  /// `android`, `ios` or `web`, as `register_device` takes it.
  String get platform;

  Future<void> init();

  Future<PushPermission> permission();

  /// Ask once, in context; never on first launch.
  Future<PushPermission> requestPermission();

  Future<String?> token();

  Stream<String> get tokenRefreshes;

  /// Messages that arrive while the app is open.
  Stream<PushMessage> get received;

  /// Messages the member tapped, including the one that started the app.
  Stream<PushMessage> get opened;
}

/// A notification the phone schedules itself.
final class Reminder {
  const new({
    required this.key,
    required this.at,
    required this.title,
    required this.body,
    required this.route,
    required this.channel,
    this.tag,
  });

  /// Stable for one reminder, so replacing the set does not duplicate it.
  final String key;
  final DateTime at;
  final String title;
  final String body;
  final String route;

  /// Android channel: `introductions`, `dates` or `safety`.
  final String channel;

  /// Shared with the server's push for the same thing, so only one shows.
  final String? tag;
}

abstract interface class LocalReminders {
  /// [onOpen] gets the route of a tapped reminder, including the one that
  /// started the app.
  Future<void> init(void Function(String route) onOpen);

  /// Replaces everything scheduled before.
  Future<void> replaceAll(List<Reminder> reminders);
}

enum CheckoutOutcome {
  finished,
  dismissed,
  failed,

  /// The payment page never opened: nothing can have been paid.
  unavailable,
}

final class CheckoutResult {
  const new(this.outcome, [this.message]);

  /// None of these proves payment: the date's `step` does.
  final CheckoutOutcome outcome;
  final String? message;
}

abstract interface class PaymentSheet {
  Future<CheckoutResult> open(PaymentOrder order);
}

final class SelfieLabels {
  const new({required this.title, required this.capture, required this.cancel});

  final String title;
  final String capture;
  final String cancel;
}

/// No camera, or the member refused it.
final class CameraUnavailable implements Exception {
  const new();
}

abstract interface class SelfieCamera {
  /// A photo taken now with the front camera, never one from the gallery, or
  /// null if the member backed out. Throws [CameraUnavailable].
  Future<Uint8List?> capture(BuildContext context, SelfieLabels labels);
}

/// A web page shown without leaving the app for good.
abstract interface class HostedPage {
  /// In a browser the page takes over this tab, for one that sends the member
  /// back when done. With [beside], for one to read, it opens in another tab
  /// and the app stays as it was.
  Future<bool> open(Uri uri, {bool beside = false});
}

enum PhotoSource { camera, library }

abstract interface class PhotoPicker {
  Future<Uint8List?> pick(PhotoSource source);
}

/// The file is not a picture this device can read.
final class UnsupportedImage implements Exception {
  const new();
}

abstract interface class PhotoEncoder {
  /// A JPEG without metadata (so without location), scaled down until its
  /// shorter side is at most [shortSide]. Throws [UnsupportedImage].
  Future<Uint8List> toJpeg(
    Uint8List bytes, {
    required int shortSide,
    int quality = 85,
  });
}

/// `failed`: neither shared nor copied, so the screen has to show the words.
enum ShareOutcome { shared, copied, dismissed, failed }

abstract interface class Sharer {
  Future<ShareOutcome> text(String text, {String? subject});

  Future<ShareOutcome> file(
    Uint8List bytes, {
    required String name,
    required String mimeType,
  });
}

abstract interface class Dialler {
  /// False if this device can't place calls; show the number instead.
  Future<bool> call(String number);
}

abstract interface class Maps {
  Future<bool> open({required String query, double? lat, double? lng});
}

abstract interface class SmsCode {
  /// The code from the next sign-in SMS, where the platform can read it with
  /// the member's consent. Null otherwise.
  Future<String?> listen();

  Future<void> stop();
}

abstract interface class LinkSource {
  /// Links that open the app, including the one that started it. A browser
  /// gives its own address to the router, so there this stays empty.
  Stream<Uri> get links;
}

abstract interface class Haptics {
  void select();

  void success();

  void warning();
}
