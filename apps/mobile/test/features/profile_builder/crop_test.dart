import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:mila/features/profile_builder/application/photo_prep.dart';
import 'package:mila/features/profile_builder/presentation/crop_frame.dart';

Uint8List _jpeg(int width, int height) =>
    img.encodeJpg(img.Image(width: width, height: height));

Future<CropWindow> _frame(
  WidgetTester tester,
  Uint8List bytes,
  Size image,
) async {
  final window = CropWindow();
  addTearDown(window.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: 500,
          child: CropFrame(
            bytes: bytes,
            imageSize: image,
            window: window,
            semanticLabel: 'Picture',
          ),
        ),
      ),
    ),
  );
  return window;
}

void main() {
  test('what is sent is a 1080 by 1350 JPEG, whatever the crop', () {
    for (final (width, height) in [(900, 1200), (3000, 2000)]) {
      final sent = finishCrop((
        bytes: _jpeg(width, height),
        left: 10,
        top: 10,
        width: 720,
        height: 900,
      ))!;
      final picture = img.decodeJpg(sent)!;
      expect((picture.width, picture.height), (1080, 1350));
    }
  });

  test('a crop that reaches past the edge is kept inside', () {
    final sent = finishCrop((
      bytes: _jpeg(800, 1000),
      left: 790,
      top: -40,
      width: 800,
      height: 1000,
    ));
    expect(sent, isNotNull);
  });

  test('the size is read from the file, and junk has none', () {
    expect(pictureSize(_jpeg(30, 40)), (width: 30, height: 40));
    expect(pictureSize(Uint8List.fromList([1, 2, 3])), isNull);
    expect(cropWidthOf(1000, 1000), 800);
    expect(cropWidthOf(720, 900), 720);
  });

  testWidgets('the frame starts on the most of the picture, a little high', (
    tester,
  ) async {
    final bytes = _jpeg(900, 1200);
    final window = await _frame(tester, bytes, const Size(900, 1200));
    final crop = window.read(bytes)!;
    expect(crop.width, closeTo(900, 1));
    expect(crop.height, closeTo(1125, 1));
    expect(crop.left, closeTo(0, 1));
    expect(crop.top, closeTo((1200 - 1125) / 4, 1));
  });

  testWidgets('dragging moves the crop and stops at the edge', (tester) async {
    final bytes = _jpeg(900, 1200);
    final window = await _frame(tester, bytes, const Size(900, 1200));
    await tester.drag(find.byType(InteractiveViewer), const Offset(0, -400));
    await tester.pumpAndSettle();
    final crop = window.read(bytes)!;
    expect(crop.top + crop.height, closeTo(1200, 1));
  });

  testWidgets('a fold or a turn keeps what was framed', (tester) async {
    final bytes = _jpeg(900, 1200);
    final window = CropWindow();
    addTearDown(window.dispose);
    Widget at(double width) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: width,
          height: width * 5 / 4,
          child: CropFrame(
            bytes: bytes,
            imageSize: const Size(900, 1200),
            window: window,
            semanticLabel: 'Picture',
          ),
        ),
      ),
    );
    await tester.pumpWidget(at(400));
    await tester.drag(find.byType(InteractiveViewer), const Offset(0, -400));
    await tester.pumpAndSettle();
    final framed = window.read(bytes)!;

    for (final width in [240.0, 440.0, 400.0]) {
      await tester.pumpWidget(at(width));
      await tester.pumpAndSettle();
      final crop = window.read(bytes)!;
      expect(crop.left, closeTo(framed.left, 0.5));
      expect(crop.top, closeTo(framed.top, 0.5));
      expect(crop.width, closeTo(framed.width, 0.5));
    }
  });
}
