import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/platform/camera_frame.dart';

import '../support/devices.dart';

void main() {
  for (final device in [Devices.landscape, Devices.phone, Devices.short]) {
    testWidgets('the picture and both buttons are on screen at $device', (
      tester,
    ) async {
      useDevice(tester, device);
      await tester.pumpWidget(
        MaterialApp(
          home: CameraFrame(
            title: 'Take a selfie',
            preview: const ColoredBox(
              key: ValueKey('preview'),
              color: Colors.grey,
            ),
            actions: [
              TextButton(onPressed: () {}, child: const Text('Cancel')),
              FilledButton(onPressed: () {}, child: const Text('Take photo')),
            ],
          ),
        ),
      );
      final screen = Offset.zero & device.size;
      for (final finder in [
        find.byKey(const ValueKey('preview')),
        find.text('Cancel'),
        find.text('Take photo'),
      ]) {
        final rect = tester.getRect(finder);
        expect(screen.expandToInclude(rect), screen, reason: '$finder');
        expect(rect.height, greaterThan(16));
      }
      // The oval the instructions speak of lies over the picture.
      expect(
        tester.getRect(find.byKey(const ValueKey('face-guide'))),
        tester.getRect(find.byKey(const ValueKey('preview'))),
      );
    });
  }
}
