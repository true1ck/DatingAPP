/// Text drawn with no surface under it gets the framework's yellow underline,
/// which no overflow or guideline check notices.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void expectNoBareText(WidgetTester tester) {
  expect([
    for (final text in tester.widgetList<RichText>(find.byType(RichText)))
      if (text.text.style?.decorationColor == const Color(0xFFFFFF00))
        text.text.toPlainText(),
  ], isEmpty);
}
