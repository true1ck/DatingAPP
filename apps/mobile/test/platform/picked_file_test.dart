/// A picture the camera or the library hands over is a temporary file holding
/// someone's face: it goes once its bytes are read.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/core/platform/platform_io.dart';
import 'package:mila/core/platform/shared.dart';

/// Answers every request with one file, or with nothing.
final class _Picker extends ImagePickerPlatform {
  new(this.file);

  final File? file;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => file == null ? null : XFile(file!.path);
}

void main() {
  late Directory directory;
  final bytes = Uint8List.fromList([1, 2, 3]);

  setUp(() => directory = Directory.systemTemp.createTempSync('picked'));
  tearDown(() => directory.deleteSync(recursive: true));

  File picture() =>
      File('${directory.path}/picture.jpg')..writeAsBytesSync(bytes);

  test('a picked photo leaves no file behind', () async {
    const picker = SystemPhotoPicker(takeBytes);
    for (final source in PhotoSource.values) {
      final file = picture();
      ImagePickerPlatform.instance = _Picker(file);
      expect(await picker.pick(source), bytes);
      expect(file.existsSync(), isFalse, reason: source.name);
    }
    ImagePickerPlatform.instance = _Picker(null);
    expect(await picker.pick(PhotoSource.library), isNull);
  });

  testWidgets('a selfie leaves no file behind', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final file = picture();
    ImagePickerPlatform.instance = _Picker(file);
    const labels = SelfieLabels(title: 't', capture: 'c', cancel: 'x');
    final taken = await tester.runAsync(
      () => const SystemSelfieCamera().capture(
        tester.element(find.byType(SizedBox)),
        labels,
      ),
    );
    expect(taken, bytes);
    expect(file.existsSync(), isFalse);
  });
}
