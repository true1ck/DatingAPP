/// Stand-ins for the platform services, for tests only.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/domain/payment.dart';

final class MemorySecureStore implements SecureStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

final class FakePush implements PushService {
  new({this.available = true});

  @override
  bool available;

  @override
  String platform = 'android';

  PushPermission status = PushPermission.granted;
  String? current = 'push-token-0123456789';
  final refreshes = StreamController<String>.broadcast();
  final messages = StreamController<PushMessage>.broadcast();
  final taps = StreamController<PushMessage>.broadcast();

  @override
  Future<void> init() async {}

  @override
  Future<PushPermission> permission() async => status;

  @override
  Future<PushPermission> requestPermission() async => status;

  @override
  Future<String?> token() async => current;

  @override
  Stream<String> get tokenRefreshes => refreshes.stream;

  @override
  Stream<PushMessage> get received => messages.stream;

  @override
  Stream<PushMessage> get opened => taps.stream;
}

final class FakeReminders implements LocalReminders {
  List<Reminder> scheduled = [];
  void Function(String route)? onOpen;

  @override
  Future<void> init(void Function(String route) onOpen) async =>
      this.onOpen = onOpen;

  @override
  Future<void> replaceAll(List<Reminder> reminders) async =>
      scheduled = reminders;
}

final class FakeLinks implements LinkSource {
  final opened = StreamController<Uri>.broadcast();

  @override
  Stream<Uri> get links => opened.stream;
}

final class FakePaymentSheet implements PaymentSheet {
  CheckoutResult result = const CheckoutResult(CheckoutOutcome.finished);

  /// Set to keep the checkout open until it is completed.
  Completer<CheckoutResult>? pending;

  @override
  Future<CheckoutResult> open(PaymentOrder order) async =>
      await pending?.future ?? result;
}

final class FakeSelfieCamera implements SelfieCamera {
  Uint8List? photo;
  Exception? error;

  @override
  Future<Uint8List?> capture(BuildContext context, SelfieLabels labels) async {
    if (error case final error?) throw error;
    return photo;
  }
}

final class FakeHostedPage implements HostedPage {
  final opened = <Uri>[];

  /// Those opened beside the app rather than in its place.
  final beside = <Uri>[];

  @override
  Future<bool> open(Uri uri, {bool beside = false}) async {
    opened.add(uri);
    if (beside) this.beside.add(uri);
    return true;
  }
}

final class FakePhotoPicker implements PhotoPicker {
  Uint8List? photo;

  @override
  Future<Uint8List?> pick(PhotoSource source) async => photo;
}

final class FakePhotoEncoder implements PhotoEncoder {
  @override
  Future<Uint8List> toJpeg(
    Uint8List bytes, {
    required int shortSide,
    int quality = 85,
  }) async => bytes;
}

final class FakeSharer implements Sharer {
  final shared = <String>[];

  /// What sharing words comes to.
  ShareOutcome outcome = ShareOutcome.shared;

  @override
  Future<ShareOutcome> text(String text, {String? subject}) async {
    shared.add(text);
    return outcome;
  }

  @override
  Future<ShareOutcome> file(
    Uint8List bytes, {
    required String name,
    required String mimeType,
  }) async {
    shared.add(name);
    return ShareOutcome.shared;
  }
}

final class FakeDialler implements Dialler {
  final called = <String>[];

  @override
  Future<bool> call(String number) async {
    called.add(number);
    return true;
  }
}

final class FakeMaps implements Maps {
  final opened = <String>[];

  @override
  Future<bool> open({required String query, double? lat, double? lng}) async {
    opened.add(query);
    return true;
  }
}

final class FakeSmsCode implements SmsCode {
  String? code;

  @override
  Future<String?> listen() async => code;

  @override
  Future<void> stop() async {}
}

final class FakeHaptics implements Haptics {
  final felt = <String>[];

  @override
  void select() => felt.add('select');

  @override
  void success() => felt.add('success');

  @override
  void warning() => felt.add('warning');
}

/// Signs nothing: links point nowhere and no picture is ever fetched.
final class FakePhotoSigner implements PhotoSigner {
  final batches = <List<String>>[];
  bool thumbnailsFail = false;
  Set<String> hidden = {};

  @override
  Future<Map<String, String>> sign(
    List<String> paths, {
    required int expiresIn,
  }) async {
    batches.add(paths);
    return {
      for (final path in paths)
        if (!hidden.contains(path)) path: 'https://files.test/$path',
    };
  }

  @override
  Future<String> signThumbnail(
    String path, {
    required int width,
    required int expiresIn,
  }) async {
    if (thumbnailsFail) throw Exception('no resizing');
    return 'https://files.test/$path?w=$width';
  }
}
