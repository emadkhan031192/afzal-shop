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

  testWidgets('LoadPage renders Buy Load + two-input Sell Load', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrap(store, const LoadPage()));
    await tester.pump();
    expect(find.text('Buy Load'), findsWidgets); // title + button
    // v16.1e fix 10a added amount chips above, so the Sell Load
    // heading sits below the fold on first pump — scroll to it first.
    await tester.scrollUntilVisible(
      find.text('Sell Load — end of day, ONE entry'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Sell Load — end of day, ONE entry'), findsOneWidget);
    expect(find.text('Zong'), findsWidgets);
    expect(find.textContaining('Showing: Today'), findsOneWidget);
    // Phase 4.1 — only two inputs; the old fields are gone. The Sell
    // Load fields sit below the fold, so scroll them into view first.
    await tester.scrollUntilVisible(
      find.text('Load Sold Today (Rs)'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Load Sold Today (Rs)'), findsOneWidget);
    expect(find.text('Commission Earned (Rs)'), findsOneWidget);
    expect(find.text('Load Deducted (Rs)'), findsNothing);
    expect(find.text('Total Load Given (Rs)'), findsNothing);
    expect(find.text('Cash Received (Rs)'), findsNothing);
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
    // Phase 4.1 — Total + Save are in the sticky bottom bar: visible
    // without scrolling.
    expect(find.text('Save Invoice'), findsOneWidget);
    expect(find.text('Total'), findsOneWidget);
    expect(find.text('Balance Due (Total − Paid)'), findsOneWidget);
  });

  testWidgets('InvoicesPage renders date bar + empty state for today', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrap(store, const InvoicesPage()));
    await tester.pump();
    expect(find.text('Invoices'), findsOneWidget);
    expect(find.textContaining('Showing: Today'), findsOneWidget);
    expect(find.text('No invoices on this date'), findsOneWidget);
  });
}
