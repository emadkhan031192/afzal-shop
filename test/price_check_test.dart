import 'package:afzal_shop_app/data/store.dart';
import 'package:afzal_shop_app/main.dart';
import 'package:afzal_shop_app/screens/price_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// App v1.1.0+10 — Price Check widget tests.
///
/// The page shows ONLY a product's name + selling price — never its buy
/// price, stock qty, totals, money, edit/delete, or a link elsewhere.
/// Unknown codes show "Not found — check the code" and nothing else.
/// The button lives on Home (after login), never on the Login screen.
void main() {
  Future<ShopStore> seededStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    await store.add('stock', {
      'name': 'Test Pen',
      'code': 'AES-1001',
      'brand': 'TestBrand',
      'buy': 200,
      'sell': 350,
      'qty': 5,
      'category': 'Stationery',
    });
    return store;
  }

  Future<void> pumpPriceCheck(WidgetTester tester, ShopStore store) async {
    await tester.pumpWidget(MaterialApp(home: PriceCheckPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Price Check'), findsOneWidget);
  }

  Future<void> checkCode(WidgetTester tester, String code) async {
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('Check price'));
    await tester.pumpAndSettle();
  }

  testWidgets('Price Check shows selling price only', (tester) async {
    final store = await seededStore();
    await pumpPriceCheck(tester, store);
    await checkCode(tester, 'AES-1001');
    // Name + selling price, big and clear.
    expect(find.text('Test Pen'), findsOneWidget);
    expect(find.text('Rs 350'), findsOneWidget);
    // Never the buy price, stock qty, totals, or any money detail.
    expect(find.text('Rs 200'), findsNothing);
    expect(find.textContaining('Buy'), findsNothing);
    expect(find.textContaining('buy'), findsNothing);
    expect(find.textContaining('Stock'), findsNothing);
    expect(find.textContaining('Qty'), findsNothing);
    expect(find.textContaining('Total'), findsNothing);
    expect(find.textContaining('Cost'), findsNothing);
    expect(find.textContaining('cost'), findsNothing);
    expect(find.textContaining('Edit'), findsNothing);
    expect(find.textContaining('Delete'), findsNothing);
  });

  testWidgets('Price Check unknown code shows not-found and nothing else', (
    tester,
  ) async {
    final store = await seededStore();
    await pumpPriceCheck(tester, store);
    await checkCode(tester, 'NOPE-9999');
    expect(find.text('Not found — check the code'), findsOneWidget);
    expect(find.text('Test Pen'), findsNothing);
    expect(find.text('Rs 350'), findsNothing);
    expect(find.text('Rs 200'), findsNothing);
  });

  testWidgets('Price Check empty store says not found, never crashes', (
    tester,
  ) async {
    final store = ShopStore(demo: true);
    await store.init();
    await pumpPriceCheck(tester, store);
    await checkCode(tester, 'AES-1001');
    expect(find.text('Not found — check the code'), findsOneWidget);
  });

  testWidgets('Price Check Back button returns to Home', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ShopShell(demo: true)));
    await tester.pumpAndSettle();
    expect(find.text('Afzal E Services'), findsWidgets);
    final button = find.text('📷 Price Check — scan to see selling price');
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Price Check'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Price Check'), findsNothing);
    expect(find.text('Afzal E Services'), findsWidgets);
  });

  testWidgets('Home shows the Price Check button after login', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ShopShell(demo: true)));
    await tester.pumpAndSettle();
    final button = find.text('📷 Price Check — scan to see selling price');
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
  });

  testWidgets('Login screen has no Price Check button', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AuthGate()));
    await tester.pump();
    expect(find.text('Sign in'), findsOneWidget);
    expect(
      find.text('📷 Price Check — scan to see selling price'),
      findsNothing,
    );
    expect(find.text('Price Check'), findsNothing);
  });
}
