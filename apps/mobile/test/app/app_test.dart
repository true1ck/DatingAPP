import 'package:flutter_test/flutter_test.dart';
import 'package:mila/app/app.dart';
import 'package:mila/app/router.dart';

void main() {
  testWidgets('shows the placeholder', (tester) async {
    await tester.pumpWidget(MilaApp(router: createRouter(configured: true)));
    await tester.pumpAndSettle();
    expect(find.text('Mila'), findsOneWidget);
    expect(find.text('Screens arrive with the new design.'), findsOneWidget);
  });

  testWidgets('says so when no project is configured', (tester) async {
    await tester.pumpWidget(MilaApp(router: createRouter(configured: false)));
    await tester.pumpAndSettle();
    expect(find.textContaining('No Supabase project'), findsOneWidget);
  });
}
