import 'package:afzal_shop_app/data/store.dart';
import 'package:afzal_shop_app/screens/sell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// TEST BUILD (test/no-scanner): the camera scanner was removed to isolate
/// the "has stopped" crash on the Vgotel Note 23. ScanPage must now be a
/// manual code-entry page — no camera, same onCode callback.
void main() {
  testWidgets('ScanPage is manual code entry, not a camera view', (
    tester,
  ) async {
    String? got;
    await tester.pumpWidget(
      MaterialApp(home: ScanPage(onCode: (c) => got = c)),
    );
    expect(find.text('Enter code manually'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'AES-1001');
    await tester.tap(find.text('Add'));
    await tester.pump();
    expect(got, 'AES-1001');
  });

  testWidgets('ScanPage does nothing on an empty code', (tester) async {
    var called = false;
    await tester.pumpWidget(
      MaterialApp(home: ScanPage(onCode: (_) => called = true)),
    );
    await tester.tap(find.text('Add'));
    await tester.pump();
    expect(called, isFalse);
  });

  test('store still works without the scanner plugin', () {
    final store = ShopStore(demo: true);
    expect(store.demo, isTrue);
  });
}
