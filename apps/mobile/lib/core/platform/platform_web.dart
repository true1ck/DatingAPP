/// Browser implementations.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/back_web.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/core/platform/shared.dart';
import 'package:mila/core/platform/text_focus_web.dart';
import 'package:mila/domain/payment.dart';
import 'package:sembast_web/sembast_web.dart';
import 'package:web/web.dart' as web;

void configurePlatform() {
  installTextFocusGuard();
  installBrowserBack();
}

Future<Database> openCacheDatabase(String name, {SembastCodec? codec}) =>
    databaseFactoryWeb.openDatabase(name, codec: codec);

Future<void> deleteCacheDatabase(String name) =>
    databaseFactoryWeb.deleteDatabase(name);

/// A browser may be shared, so messages are never kept there.
const cachesMessages = false;

/// Browser push is off in this version; updates show inside the app.
PushService createPushService(Env env) => const NoPush('web');

LocalReminders createLocalReminders() => const NoReminders();

final class NoReminders implements LocalReminders {
  const new();

  @override
  Future<void> init(void Function(String route) onOpen) async {}

  @override
  Future<void> replaceAll(List<Reminder> reminders) async {}
}

SmsCode createSmsCode() => const NoSmsCode();

/// The field is marked `one-time-code`; the browser does the rest.
final class NoSmsCode implements SmsCode {
  const new();

  @override
  Future<String?> listen() async => null;

  @override
  Future<void> stop() async {}
}

LinkSource createLinkSource() => const NoLinks();

final class NoLinks implements LinkSource {
  const new();

  @override
  Stream<Uri> get links => const Stream.empty();
}

PaymentSheet createPaymentSheet() => WebCheckout();

@JS('Razorpay')
extension type _Razorpay._(JSObject _) implements JSObject {
  external factory(JSObject options);
  external void open();
  external void on(String event, JSFunction handler);
}

/// Razorpay Checkout, loaded only when someone is about to pay.
final class WebCheckout implements PaymentSheet {
  static const _source = 'https://checkout.razorpay.com/v1/checkout.js';
  Future<void>? _loaded;

  Future<void> _load() => _loaded ??= () {
    final done = Completer<void>();
    final script = web.HTMLScriptElement()..src = _source;
    script
      ..onload = ((web.Event _) => done.complete()).toJS
      ..onerror = ((web.Event _) {
        _loaded = null;
        script.remove();
        done.completeError(const CheckoutUnavailable());
      }).toJS;
    web.document.head!.append(script);
    return done.future;
  }();

  @override
  Future<CheckoutResult> open(PaymentOrder order) async {
    try {
      await _load();
    } on CheckoutUnavailable {
      return const CheckoutResult(CheckoutOutcome.failed);
    }
    final done = Completer<CheckoutResult>();
    var failed = false;
    void finish(CheckoutOutcome outcome) {
      if (!done.isCompleted) done.complete(CheckoutResult(outcome));
    }

    final prefill = JSObject()
      ..setProperty('contact'.toJS, order.prefillContact.toJS);
    final email = order.prefillEmail;
    if (email != null) prefill.setProperty('email'.toJS, email.toJS);
    final modal = JSObject()
      ..setProperty(
        'ondismiss'.toJS,
        (() => finish(
          failed ? CheckoutOutcome.failed : CheckoutOutcome.dismissed,
        )).toJS,
      );
    final options = JSObject()
      ..setProperty('key'.toJS, order.keyId.toJS)
      ..setProperty('order_id'.toJS, order.orderId.toJS)
      ..setProperty('amount'.toJS, order.amountPaise.toJS)
      ..setProperty('currency'.toJS, order.currency.toJS)
      ..setProperty('name'.toJS, order.name.toJS)
      ..setProperty('description'.toJS, order.description.toJS)
      ..setProperty('prefill'.toJS, prefill)
      ..setProperty('modal'.toJS, modal)
      ..setProperty(
        'handler'.toJS,
        ((JSAny? _) => finish(CheckoutOutcome.finished)).toJS,
      );
    _Razorpay(options)
      // The sheet stays open after a failure so the member can try again.
      ..on('payment.failed', ((JSAny? _) => failed = true).toJS)
      ..open();
    return await done.future;
  }
}

final class CheckoutUnavailable implements Exception {
  const new();
}

PhotoEncoder createPhotoEncoder() => const CanvasPhotoEncoder();

Uint8List _jpegFromCanvas(web.HTMLCanvasElement canvas, int quality) {
  final url = canvas.toDataURL('image/jpeg', (quality / 100).toJS);
  return base64Decode(url.substring(url.indexOf(',') + 1));
}

/// Redraws on a canvas, which drops all metadata. A format the browser can't
/// decode (HEIC in most) is refused.
final class CanvasPhotoEncoder implements PhotoEncoder {
  const new();

  @override
  Future<Uint8List> toJpeg(
    Uint8List bytes, {
    required int shortSide,
    int quality = 85,
  }) async {
    final web.ImageBitmap bitmap;
    try {
      final blob = web.Blob([bytes.toJS].toJS);
      bitmap = await web.window.createImageBitmap(blob).toDart;
    } on Object catch (error) {
      logError('image not readable', error);
      throw const UnsupportedImage();
    }
    final shorter = bitmap.width < bitmap.height ? bitmap.width : bitmap.height;
    final scale = shorter > shortSide ? shortSide / shorter : 1.0;
    final canvas = web.HTMLCanvasElement()
      ..width = (bitmap.width * scale).round()
      ..height = (bitmap.height * scale).round();
    (canvas.getContext('2d')! as web.CanvasRenderingContext2D).drawImage(
      bitmap,
      0,
      0,
      canvas.width,
      canvas.height,
    );
    bitmap.close();
    return _jpegFromCanvas(canvas, quality);
  }
}

/// A picked picture's bytes. A browser hands over no file to remove.
Future<Uint8List> takeBytes(XFile file) => file.readAsBytes();

SelfieCamera createSelfieCamera() => const BrowserSelfieCamera();

/// A live preview from the front camera. There is no file upload.
final class BrowserSelfieCamera implements SelfieCamera {
  const new();

  @override
  Future<Uint8List?> capture(BuildContext context, SelfieLabels labels) async {
    final web.MediaStream stream;
    try {
      stream = await web.window.navigator.mediaDevices
          .getUserMedia(
            web.MediaStreamConstraints(
              video: <String, Object>{'facingMode': 'user'}.jsify()!,
              audio: false.toJS,
            ),
          )
          .toDart;
    } on Object catch (error) {
      logError('camera unavailable', error);
      throw const CameraUnavailable();
    }
    try {
      if (!context.mounted) return null;
      return await showDialog<Uint8List>(
        context: context,
        builder: (context) => _CameraDialog(stream: stream, labels: labels),
      );
    } finally {
      for (final track in stream.getTracks().toDart) {
        track.stop();
      }
    }
  }
}

class _CameraDialog extends StatefulWidget {
  const new({required this.stream, required this.labels});

  final web.MediaStream stream;
  final SelfieLabels labels;

  @override
  State<_CameraDialog> createState() => _CameraDialogState();
}

class _CameraDialogState extends State<_CameraDialog> {
  web.HTMLVideoElement? _video;

  void _attach(Object element) {
    final video = element as web.HTMLVideoElement
      ..autoplay = true
      ..muted = true
      ..srcObject = widget.stream
      ..setAttribute('playsinline', 'true')
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover'
      // A mirror is what people expect to see; the photo is not mirrored.
      ..style.transform = 'scaleX(-1)';
    _video = video;
  }

  void _take() {
    final video = _video;
    if (video == null || video.videoWidth == 0) return;
    final canvas = web.HTMLCanvasElement()
      ..width = video.videoWidth
      ..height = video.videoHeight;
    (canvas.getContext('2d')! as web.CanvasRenderingContext2D).drawImage(
      video,
      0,
      0,
    );
    Navigator.of(context).pop(_jpegFromCanvas(canvas, 90));
  }

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                widget.labels.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            AspectRatio(
              aspectRatio: 3 / 4,
              child: HtmlElementView.fromTagName(
                tagName: 'video',
                onElementCreated: _attach,
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(widget.labels.cancel),
                  ),
                  FilledButton(
                    onPressed: _take,
                    child: Text(widget.labels.capture),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
