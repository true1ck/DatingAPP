/// Implementations that are the same on phones and in the browser.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Keychain or Keystore on phones. In a browser the same package keeps an
/// encrypted value in local storage, which is weaker.
final class PluginSecureStore implements SecureStore {
  const new();

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// The system's photo picker or camera (a file input in the browser).
final class SystemPhotoPicker implements PhotoPicker {
  const new(this._take);

  /// Reads what was picked; on a phone it also removes the temporary file.
  final Future<Uint8List> Function(XFile) _take;

  @override
  Future<Uint8List?> pick(PhotoSource source) async {
    final file = await ImagePicker().pickImage(
      source: switch (source) {
        PhotoSource.camera => ImageSource.camera,
        PhotoSource.library => ImageSource.gallery,
      },
      requestFullMetadata: false,
    );
    return file == null ? null : await _take(file);
  }
}

/// The share sheet; a browser without one copies the text instead.
final class SystemSharer implements Sharer {
  const new([this._share]);

  /// The plugin, unless a test stands in for it.
  final Future<ShareResult> Function(ShareParams params)? _share;

  Future<ShareResult> _send(ShareParams params) =>
      (_share ?? SharePlus.instance.share)(params);

  @override
  Future<ShareOutcome> text(String text, {String? subject}) async {
    try {
      final result = await _send(
        // Without a share sheet the browser would open an email otherwise.
        ShareParams(text: text, subject: subject, mailToFallbackEnabled: false),
      );
      // "Unavailable" is the answer of a browser that did share, and of a
      // phone that can't tell: the sheet was shown either way.
      return result.status == ShareResultStatus.dismissed
          ? ShareOutcome.dismissed
          : ShareOutcome.shared;
    } on Exception {
      // No share sheet.
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } on Exception {
        // A browser may refuse the clipboard too, as after waiting on a server.
        return ShareOutcome.failed;
      }
      return ShareOutcome.copied;
    }
  }

  @override
  Future<ShareOutcome> file(
    Uint8List bytes, {
    required String name,
    required String mimeType,
  }) async {
    final result = await _send(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: mimeType)],
        fileNameOverrides: [name],
      ),
    );
    return result.status == ShareResultStatus.success
        ? ShareOutcome.shared
        : ShareOutcome.dismissed;
  }
}

final class UrlHostedPage implements HostedPage {
  const new();

  @override
  Future<bool> open(Uri uri, {bool beside = false}) => launchUrl(
    uri,
    // An in-app browser shows web pages only; a mail link needs the mail app.
    mode: kIsWeb || uri.isScheme('mailto')
        ? LaunchMode.platformDefault
        : LaunchMode.inAppBrowserView,
    webOnlyWindowName: beside ? '_blank' : '_self',
  );
}

final class UrlDialler implements Dialler {
  const new();

  @override
  Future<bool> call(String number) async {
    try {
      return await launchUrl(Uri(scheme: 'tel', path: number));
    } on PlatformException {
      return false;
    }
  }
}

final class UrlMaps implements Maps {
  const new();

  @override
  Future<bool> open({required String query, double? lat, double? lng}) async {
    final place = lat != null && lng != null ? '$lat,$lng' : query;
    final uri = defaultTargetPlatform == TargetPlatform.iOS
        ? Uri.https('maps.apple.com', '/', {'q': query, 'll': ?_ll(lat, lng)})
        : Uri.https('www.google.com', '/maps/search/', {
            'api': '1',
            'query': place,
          });
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  }

  static String? _ll(double? lat, double? lng) =>
      lat != null && lng != null ? '$lat,$lng' : null;
}

final class PluginHaptics implements Haptics {
  const new();

  @override
  void select() => unawaited(HapticFeedback.selectionClick());

  @override
  void success() => unawaited(HapticFeedback.mediumImpact());

  @override
  void warning() => unawaited(HapticFeedback.heavyImpact());
}

/// For browsers, builds without Firebase, and tests of code that only needs
/// push to be absent.
final class NoPush implements PushService {
  const new(this.platform);

  @override
  final String platform;

  @override
  bool get available => false;

  @override
  Future<void> init() async {}

  @override
  Future<PushPermission> permission() async => PushPermission.unavailable;

  @override
  Future<PushPermission> requestPermission() async =>
      PushPermission.unavailable;

  @override
  Future<String?> token() async => null;

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Stream<PushMessage> get received => const Stream.empty();

  @override
  Stream<PushMessage> get opened => const Stream.empty();
}
