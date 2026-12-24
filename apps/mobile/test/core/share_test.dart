import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/core/platform/shared.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final copied = <Object?>[];
  setUp(() {
    copied.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text']);
          }
          return null;
        });
  });

  test('a browser that shared is not told the words were copied', () async {
    final sharer = SystemSharer((_) async => ShareResult.unavailable);
    expect(await sharer.text('Join me'), ShareOutcome.shared);
    expect(copied, isEmpty);
  });

  test('closing the sheet shares nothing and copies nothing', () async {
    final sharer = SystemSharer(
      (_) async => const ShareResult('', ShareResultStatus.dismissed),
    );
    expect(await sharer.text('Join me'), ShareOutcome.dismissed);
    expect(copied, isEmpty);
  });

  test('words that can neither be shared nor copied are said to be', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'copy_fail');
          }
          return null;
        });
    final sharer = SystemSharer((_) => throw Exception('no share sheet'));
    expect(await sharer.text('Join me'), ShareOutcome.failed);
  });

  test('without a share sheet the words are copied, not mailed', () async {
    ShareParams? sent;
    final sharer = SystemSharer((params) {
      sent = params;
      throw Exception('Navigator.canShare() is unavailable');
    });
    expect(await sharer.text('Join me'), ShareOutcome.copied);
    expect(sent!.mailToFallbackEnabled, isFalse);
    expect(copied, ['Join me']);
  });
}
