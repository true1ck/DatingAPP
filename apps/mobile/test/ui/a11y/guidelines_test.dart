import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/screens.dart';

/// Screens whose words all sit on a plain surface. Words over pictures are
/// covered by the shading test in `tokens_test.dart`.
final Map<String, Widget Function()> _plain = {
  'events': eventsScreen,
  'waitlist': waitlistScreen,
  'verify': verifyScreen,
  'preferences': preferencesScreen,
  'interview': interviewScreen,
  'sign_in': () => signInScreen(
    phone: TextEditingController(text: '98450 12345'),
    code: TextEditingController(text: '482'),
  ),
  'you': youScreen,
  'today': todayScreen,
  'reveal': revealScreen,
};

final Map<String, Widget Function()> _pictured = {
  'welcome': welcomeScreen,
  'intros': introsScreen,
  'profile': profileScreen,
  'dates': datesScreen,
};

void main() {
  for (final brightness in Brightness.values) {
    for (final MapEntry(key: name, value: screen) in {
      ..._plain,
      ..._pictured,
    }.entries) {
      testWidgets('$name, ${brightness.name}', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpUi(tester, screen(), brightness: brightness);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        if (_plain.containsKey(name)) {
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        }
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }
  }
}
