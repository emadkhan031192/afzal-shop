import 'package:afzal_shop_app/core/money.dart';
import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:afzal_shop_app/main.dart';
import 'package:afzal_shop_app/screens/money.dart';
import 'package:afzal_shop_app/widgets/store_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// v16 UI port tests: Dashboard buttons + view toggle, Quick Sale tiles
/// and Load maths, the Print picker (Printing-category only, read-only
/// price), the over-balance Transactions rejection, delete reversal,
/// Cash In, fonts, dashboard view and monthly shop expenses.
///
/// All store behaviour here is driven through the real demo store —
/// these tests fail if the money engine does not implement the contract
/// (see the task: sellLoadSimple / recordOnlineTxn / deleteRecord /
/// addCashIn / monthly expenses / dashboard view / font family).
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  Widget wrapStore(ShopStore store, Widget child) => MaterialApp(
    home: StoreScope(store: store, child: child),
  );

  /// Scroll [target] into view inside [scrollable], then expect it.
  /// The dashboard, the invoice form and the Quick Sale grid all build
  /// lazily — below-the-fold widgets are not in the tree until scrolled
  /// to, so a bare `find` misses them.
  Future<void> scrollTo(
    WidgetTester tester,
    Finder target,
    Finder scrollable,
  ) async {
    await tester.scrollUntilVisible(target, 300, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(target, findsWidgets);
  }

  /// Scroll the Home dashboard list until [text] is visible.
  Future<void> seeOnDashboard(WidgetTester tester, String text) async {
    await scrollTo(
      tester,
      find.text(text),
      find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }

  /// Scroll the Invoice form list until [text] is visible.
  /// `scrollUntilVisible` wants the inner `Scrollable`, not the
  /// `ListView` that builds it.
  Future<void> seeOnInvoiceForm(WidgetTester tester, String text) async {
    await scrollTo(
      tester,
      find.text(text),
      find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }

  /// Scroll the Quick Sale tile grid until the tile is visible, then tap it.
  Future<void> tapQuickTile(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(
      find.text(label),
      200,
      scrollable: find
          .descendant(
            of: find.byType(GridView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('Dashboard 4 buttons + view toggle render', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ShopShell(demo: true)));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '+ New Sale'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Print'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Load'), findsOneWidget);
    expect(find.text('Send'), findsWidgets);
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('With expenses'), findsOneWidget);
    expect(find.text('PRIMARY TOTAL'), findsOneWidget);
    expect(find.text('Cash + Load + Online'), findsOneWidget);
    for (final label in [
      'Cash in Shop',
      'Load Balance',
      'Online Accounts',
      'Primary Profit (before shop expense)',
      'Profit after expenses',
      'Shop expenses this month',
      'By category',
      'Needs attention',
      'Recent invoices',
      'Revenue Overview — last 7 days',
      'By Source — today',
    ]) {
      await seeOnDashboard(tester, label);
    }
  });

  testWidgets('Dashboard view toggle switches the big total', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ShopShell(demo: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('With expenses'));
    await tester.pumpAndSettle();
    expect(find.text('TOTAL AFTER EXPENSES'), findsOneWidget);
    expect(find.textContaining('expenses ='), findsOneWidget);
    await tester.tap(find.text('Current'));
    await tester.pumpAndSettle();
    expect(find.text('PRIMARY TOTAL'), findsOneWidget);
  });

  testWidgets('Quick Sale tiles render', (tester) async {
    final store = await demoStore();
    await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick Sale'));
    await tester.pumpAndSettle();
    expect(find.text('Services'), findsOneWidget);
    expect(find.text('Printing'), findsOneWidget);
    expect(find.text('Transactions'), findsOneWidget);
    expect(find.text('Load'), findsOneWidget);
  });

  testWidgets('Quick Sale Load tile maths: 2500 / 200 → Deducted 2300', (
    tester,
  ) async {
    final store = await demoStore();
    // Give Zong load first, so the "left" figure is real: buy 5000
    // for 5120, then sell 2500 / 200 → 2820 left. Fix 5 (v16.1e):
    // Buy Load refuses Cash below zero — seed cash first.
    await store.setCashOpening(9800);
    await store.buyLoad(company: 'Zong', invested: 5000, worth: 5120);
    expect(store.loadBalance('Zong'), 5120);
    await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick Sale'));
    await tester.pumpAndSettle();
    await tapQuickTile(tester, 'Load');
    expect(find.text('Quick Sale — Load'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Load Sold Today (Rs)'),
      '2500',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Commission Earned (Rs)'),
      '200',
    );
    await tester.pump();
    expect(
      find.textContaining('Deducted = Sold − Commission = Rs 2,300'),
      findsOneWidget,
    );
    expect(find.textContaining('2,820 left'), findsOneWidget);
    expect(find.textContaining('Cash +Rs 2,500'), findsOneWidget);
    expect(find.textContaining('Profit +Rs 200'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('End-of-day load sale saved'), findsOneWidget);
    expect(store.loadBalance('Zong'), 2820);
  });

  testWidgets('Quick Sale Load refuses Commission > Sold', (tester) async {
    final store = await demoStore();
    await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick Sale'));
    await tester.pumpAndSettle();
    await tapQuickTile(tester, 'Load');
    await tester.enterText(
      find.widgetWithText(TextField, 'Load Sold Today (Rs)'),
      '100',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Commission Earned (Rs)'),
      '200',
    );
    await tester.pump();
    expect(
      find.text('Commission cannot be more than Load Sold'),
      findsOneWidget,
    );
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(store.col('loadTxns'), isEmpty);
    expect(store.col('sales'), isEmpty);
  });

  testWidgets(
    '+ Print picker shows only Printing-category services, price auto-fills',
    (tester) async {
      final store = await demoStore();
      // Give the seed printing services real prices (they seed at 0).
      for (final s in store.services) {
        if (s['name'] == 'Photocopy') s['price'] = 10.0;
        if (s['name'] == 'Photo Printing') s['price'] = 80.0;
      }
      await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
      await tester.pumpAndSettle();
      await seeOnInvoiceForm(tester, '+ Print');
      await tester.tap(find.text('+ Print'));
      await tester.pumpAndSettle();
      // Group headings + printing services only.
      expect(find.text('Photo'), findsWidgets);
      expect(find.text('Black & White'), findsWidgets);
      expect(find.textContaining('Photo Printing'), findsWidgets);
      expect(find.textContaining('Photocopy'), findsWidgets);
      expect(find.textContaining('Videography'), findsNothing);
      expect(find.textContaining('CV Designing'), findsNothing);
      // Pick Photocopy: the rate auto-fills (Rs 10 / page); the line's
      // price can still be adjusted on the invoice afterwards.
      await tester.tap(find.textContaining('Photocopy').first);
      await tester.pumpAndSettle();
      expect(find.text('Rate: Rs 10 / page'), findsOneWidget);
      expect(
        find.text(
          'Price auto-fills from Services List — adjust it on the invoice line if needed.',
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Pages / Quantity'),
        '3',
      );
      await tester.pump();
      expect(find.text('Total: Rs 30'), findsOneWidget);
      await tester.tap(find.text('Add line'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Photocopy — Single'), findsOneWidget);
    },
  );

  testWidgets('+ Service picker shows only non-printing services', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
    await tester.pumpAndSettle();
    await seeOnInvoiceForm(tester, '+ Service');
    await tester.tap(find.text('+ Service'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Videography'), findsWidgets);
    expect(find.textContaining('Photocopy'), findsNothing);
    expect(find.textContaining('Photo Printing'), findsNothing);
  });

  testWidgets('Transactions Send over balance shows the rejection', (
    tester,
  ) async {
    final store = await demoStore();
    expect(store.onlineBalance('Easypaisa'), 0);
    // Store level: the exact contract message, nothing saved.
    var message = '';
    try {
      await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'send',
        amount: 1000,
      );
    } on StateError catch (e) {
      message = e.message;
    }
    expect(message, contains('Not enough in Easypaisa'));
    expect(store.col('etxns'), isEmpty);
    expect(store.onlineBalance('Easypaisa'), 0);
    // Widget level: the Quick Sale Transactions form shows it.
    await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick Sale'));
    await tester.pumpAndSettle();
    await tapQuickTile(tester, 'Transactions');
    expect(find.text('Quick Sale — Transactions'), findsOneWidget);
    expect(find.textContaining('Easypaisa balance: Rs 0'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Amount (Rs)'),
      '1000',
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not enough in Easypaisa'), findsWidgets);
    expect(store.col('etxns'), isEmpty);
  });

  testWidgets('Delete of a cash sale reverses Cash and Total', (tester) async {
    final store = await demoStore();
    expect(store.cashBalance, 0);
    expect(store.totalMoneyNow(), 0);
    final number = await store.createInvoice(
      lines: [
        const InvoiceLine(kind: 'service', name: 'Test Service', price: 500),
      ],
      paidNow: 500,
      pocket: 'Cash',
    );
    expect(number, startsWith('INV-'));
    expect(store.cashBalance, 500);
    expect(store.totalMoneyNow(), 500);
    final id = store.col('invoices').first['id'] as String;
    final description = store.describeDelete('invoices', id);
    expect(description, isNotEmpty);
    await store.deleteRecord('invoices', id);
    expect(store.col('invoices'), isEmpty);
    expect(store.cashBalance, 0);
    expect(store.totalMoneyNow(), 0);
  });

  testWidgets('Cash In form saves and raises Total', (tester) async {
    final store = await demoStore();
    expect(store.totalMoneyNow(), 0);
    await store.addCashIn(
      source: 'Test',
      amount: 1000,
      pocket: 'Cash',
      date: Ui.todayKey(),
      note: '',
    );
    expect(store.cashBalance, 1000);
    expect(store.totalMoneyNow(), 1000);
  });

  testWidgets('Font options map through ShopTheme.themeFor', (tester) async {
    final store = await demoStore();
    expect(store.fontFamily, 'Poppins');
    await store.setFontFamily('Inter');
    expect(store.fontFamily, 'Inter');
    expect(
      ShopTheme.themeFor('Inter').textTheme.bodyMedium?.fontFamily,
      'Inter',
    );
    expect(
      ShopTheme.themeFor('Poppins').textTheme.bodyMedium?.fontFamily,
      'Poppins',
    );
    expect(ShopTheme.themeFor('Syne').textTheme.bodyMedium?.fontFamily, 'Syne');
    expect(
      ShopTheme.themeFor('System').textTheme.bodyMedium?.fontFamily,
      isNot('Poppins'),
    );
    await store.setFontFamily('Poppins');
    expect(store.fontFamily, 'Poppins');
  });

  testWidgets('Dashboard view persists through the store', (tester) async {
    final store = await demoStore();
    expect(store.dashboardView, 'current');
    await store.setDashboardView('expenses');
    expect(store.dashboardView, 'expenses');
    await store.setDashboardView('current');
    expect(store.dashboardView, 'current');
  });

  testWidgets('Monthly shop expenses: empty, add, pay, unmark', (tester) async {
    final store = await demoStore();
    final monthKey = Ui.monthKey();
    expect(store.monthlyShopExpenses, isEmpty);
    expect(store.monthlyPaidCount(monthKey), (paid: 0, total: 0));
    expect(store.secondaryTotal(), store.totalMoneyNow());
    await store.addMonthlyShopExpense(name: 'Rent', amount: 15000);
    expect(store.monthlyShopExpenses.length, 1);
    expect(store.monthlyPaidCount(monthKey), (paid: 0, total: 1));
    expect(store.unpaidMonthlyShopExpenses(monthKey), 15000);
    // Secondary = Total − unpaid, NOT floored at 0 by the store
    // (Total is 0 here, so Secondary is −15000).
    expect(store.secondaryTotal(), -15000);
    final id = store.monthlyShopExpenses.first['id'] as String;
    // Fix 5 (v16.1e): Mark Paid from Cash refuses Cash below zero —
    // seed the shop's cash first (after the -15000 check above, so
    // that assertion still sees Total 0).
    await store.setCashOpening(20000);
    await store.markMonthlyPaid(id, pocket: 'Cash');
    expect(store.monthlyPaidCount(monthKey), (paid: 1, total: 1));
    expect(store.unpaidMonthlyShopExpenses(monthKey), 0);
    expect(store.secondaryTotal(), store.totalMoneyNow());
    await store.unmarkMonthlyPaid(id, monthKey);
    expect(store.monthlyPaidCount(monthKey), (paid: 0, total: 1));
    await store.removeMonthlyShopExpense(id);
    expect(store.monthlyShopExpenses, isEmpty);
  });

  testWidgets('Set balance updates one online account only', (tester) async {
    final store = await demoStore();
    await store.setOnlineBalance('Easypaisa', 5000);
    expect(store.onlineBalance('Easypaisa'), 5000);
    expect(store.onlineBalance('JazzCash'), 0);
    expect(store.onlineTotal(), 5000);
  });

  testWidgets('Invoice preview sits above the form with Save actions', (
    tester,
  ) async {
    final store = await demoStore();
    await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Invoice preview'), findsOneWidget);
    expect(find.textContaining('Next invoice: INV-'), findsOneWidget);
    expect(find.text('Save Invoice'), findsOneWidget);
    expect(find.text('Save + Print'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Total'), findsWidgets);
    expect(find.text('Balance Due (Total − Paid)'), findsOneWidget);
    // The Professional preview is tall — 'Saved customers' and the
    // payment dropdown sit below the fold now, so scroll to them.
    await seeOnInvoiceForm(tester, 'Saved customers');
    expect(find.text('Saved customers'), findsOneWidget);
    await seeOnInvoiceForm(tester, 'Save this customer permanently');
    // All 7 payment pockets in the dropdown.
    await seeOnInvoiceForm(tester, 'Payment method');
    // Tap the dropdown's own 'Cash' (the preview's Date & Payment box
    // also shows 'Cash', so scope the tap to the dropdown).
    await tester.tap(
      find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.text('Cash'),
      ),
    );
    await tester.pumpAndSettle();
    for (final p in [
      'Cash',
      'Easypaisa',
      'JazzCash',
      'UBL',
      'Bank of Khyber',
      'Bank',
      'Udhar',
    ]) {
      expect(find.text(p), findsWidgets);
    }
  });
}
