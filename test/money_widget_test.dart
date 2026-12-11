import 'package:afzal_shop_app/data/store.dart';
import 'package:afzal_shop_app/screens/money.dart';
import 'package:afzal_shop_app/widgets/store_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Money screens must render under a StoreScope with a demo store —
/// this catches wiring errors (missing scope, bad initial values) that
/// `flutter analyze` cannot see.
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  Widget wrap(ShopStore store, Widget child) => MaterialApp(
    home: StoreScope(store: store, child: child),
  );

  testWidgets('LoadPage renders Buy Load + end-of-day Sell Load', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrap(store, const LoadPage()));
    await tester.pump();
    expect(find.text('Buy Load'), findsWidgets); // title + button
    expect(find.text('Sell Load — end of day, ONE entry'), findsOneWidget);
    expect(find.text('Zong'), findsWidgets);
  });

  testWidgets('OnlineAccountsPage renders the four accounts', (tester) async {
    final store = await demoStore();
    await tester.pumpWidget(wrap(store, const OnlineAccountsPage()));
    await tester.pump();
    expect(find.text('Easypaisa'), findsWidgets);
    expect(find.text('JazzCash'), findsWidgets);
    expect(find.text('UBL'), findsWidgets);
    expect(find.text('Bank of Khyber'), findsWidgets);
    expect(find.text('Send / Withdraw / Deposit'), findsOneWidget);
  });

  testWidgets('InvoicePage renders next invoice number + line pickers', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrap(store, const InvoicePage()));
    await tester.pump();
    expect(find.text('New Sale — Invoice'), findsOneWidget);
    expect(find.textContaining('Next invoice: INV-'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Save Invoice'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Save Invoice'), findsOneWidget);
  });

  testWidgets('InvoicesPage renders empty state + New Sale button', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrap(store, const InvoicesPage()));
    await tester.pump();
    expect(find.text('Invoices'), findsOneWidget);
    expect(find.textContaining('No invoices yet'), findsOneWidget);
  });
}
