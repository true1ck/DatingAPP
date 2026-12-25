import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/devices.dart';
import 'support/harness.dart';

const _place = 'MH Test Cafe (member-h)';

void main() {
  for (final device in [smallPhone, foldOuter, phone]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('the way back keeps clear of the name on $device at $scale', (
        tester,
      ) async {
        await pumpUi(
          tester,
          MilaScaffold(
            onBack: () {},
            backLabel: 'Back',
            picture: const PlacePhoto(name: _place, height: 170),
            body: const SizedBox(height: 40),
          ),
          device: device,
          textScale: scale,
        );
        final back = tester.getRect(find.byType(IconButton).first);
        final name = tester.getRect(find.text(_place));
        expect(back.overlaps(name), isFalse, reason: '$back over $name');
        expect(name.height, greaterThan(12));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
