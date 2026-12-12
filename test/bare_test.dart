import 'package:afzal_shop_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('bare hello screen shows the test label', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const BareTestApp());
    expect(find.text('Afzal Shop Test — Hello'), findsOneWidget);
    expect(find.text('BARE HELLO v1.1.0-test2'), findsOneWidget);
  });
}
