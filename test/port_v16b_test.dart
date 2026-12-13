import 'package:afzal_shop_app/core/money.dart';
import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:afzal_shop_app/main.dart';
import 'package:afzal_shop_app/screens/money.dart';
import 'package:afzal_shop_app/screens/more.dart';
import 'package:afzal_shop_app/screens/services.dart';
import 'package:afzal_shop_app/widgets/store_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 2 port of web v16b (Phase 1) into the Flutter app (v1.1.0+8):
/// printing price list on the Printing tab, Quick Sale Products tile,
/// invoice Load/Online buttons, + Custom line + per-line editable price,
/// and the five app invoice formats (Classic / Minimal / Professional /
/// Text / Thermal + Thermal Print / Thermal PDF).
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  Widget wrapStore(ShopStore store, Widget child) => MaterialApp(
    home: StoreScope(store: store, child: child),
  );

  /// Scroll [target] into view inside the first ListView scrollable.
  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(
      target,
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  /// Scroll the Quick Sale tile grid until the tile is visible, then tap it.
  /// The grid builds lazily — the 5th tile sits below the fold.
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

  group('Store — printing price list (one list, two places)', () {
    test(
      'updateServicePrice follows in picker + Quick Sale, list keeps it',
      () async {
        final store = await demoStore();
        expect(store.printRateForService('B&W print L'), 20);
        final row = store.services.firstWhere(
          (s) => (s['name'] as String?) == 'B&W print L',
        );
        await store.updateServicePrice(row['id'] as String, 25);
        expect(store.printRateForService('B&W print L'), 25);
        expect(
          store.printingServices().firstWhere(
            (s) => (s['name'] as String?) == 'B&W print L',
          )['price'],
          25,
        );
        // Unknown id: no-op, nothing crashes.
        await store.updateServicePrice('sv-nope', 99);
        expect(store.printRateForService('B&W print L'), 25);
      },
    );

    test(
      'Services List shows non-printing only; Scanning stays out of printing',
      () async {
        final store = await demoStore();
        final nonPrinting = store.nonPrintingServices();
        expect(
          nonPrinting.any((s) => (s['name'] as String?) == 'B&W print L'),
          isFalse,
        );
        expect(
          nonPrinting.any((s) => (s['name'] as String?) == 'Photocopy'),
          isFalse,
        );
        expect(
          nonPrinting.any((s) => (s['name'] as String?) == 'Scanning'),
          isTrue,
        );
        expect(
          nonPrinting.any((s) => (s['name'] as String?) == 'CV Designing'),
          isTrue,
        );
        expect(
          store.printingServices().any(
            (s) => (s['name'] as String?) == 'Scanning',
          ),
          isFalse,
        );
        // Groups: Photo / Colour / B&W in web v16b order.
        final groups = store
            .printingServices()
            .map((s) => store.printGroupOf(s['name'] as String? ?? ''))
            .toList();
        expect(groups.first, 'Photo');
        expect(groups, containsAll(['Photo', 'Colour', 'B&W']));
      },
    );
  });

  group('Store — + Custom invoice line', () {
    test('custom line posts to Sales + ledger, creates no service, touches no stock; delete reverses', () async {
      final store = await demoStore();
      await store.setCashOpening(1000);
      final servicesBefore = store.services.length;
      final stockId = await store.add('stock', {
        'name': 'Test Pen',
        'code': 'AES-9001',
        'sell': 100.0,
        'buy': 60.0,
        'qty': 10,
      });
      final number = await store.createInvoice(
        lines: const [
          InvoiceLine(
            kind: 'custom',
            name: 'Urgent file work',
            price: 500,
            qty: 2,
          ),
          InvoiceLine(kind: 'service', name: 'CV Designing', price: 250),
        ],
        paidNow: 1250,
        pocket: 'Cash',
      );
      expect(store.cashBalance, 2250); // 1000 + 1000 custom + 250 service
      expect(store.todayEarned(), 1250);
      final customSale = store
          .col('sales')
          .firstWhere((s) => s['type'] == 'custom' && s['invoiceNo'] == number);
      expect(customSale['amount'], 1000);
      expect(customSale['profit'], 1000);
      expect(store.services.length, servicesBefore); // no service created
      expect(
        store.col('stock').firstWhere((p) => p['id'] == stockId)['qty'],
        10,
      ); // stock untouched
      // Delete the invoice: cash back, custom sale gone, ledger row gone.
      final inv = store
          .col('invoices')
          .firstWhere((i) => i['number'] == number);
      await store.deleteRecord('invoices', inv['id'] as String);
      expect(store.cashBalance, 1000);
      expect(
        store.col('sales').where((s) => s['invoiceNo'] == number),
        isEmpty,
      );
      expect(store.moneyTxns.where((t) => t['invoiceNo'] == number), isEmpty);
    });

    test('standalone custom sale deletes with full ledger reversal', () async {
      final store = await demoStore();
      await store.setCashOpening(500);
      final id = await store.createSale({
        'type': 'custom',
        'desc': 'Urgent file work',
        'customer': '',
        'phone': '',
        'amount': 300.0,
        'profit': 300.0,
        'qty': 1,
        'payment': 'Cash',
        'date': Ui.todayKey(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      expect(id, isNotNull);
      expect(store.cashBalance, 800);
      await store.deleteRecord('sales', id!);
      expect(store.cashBalance, 500);
      expect(store.col('moneyTxns'), isEmpty);
    });
  });

  group('Store — per-line price is per-invoice only', () {
    test(
      'edited line price never changes the Services List or Stock price',
      () async {
        final store = await demoStore();
        final stockId = await store.add('stock', {
          'name': 'Test Notebook',
          'code': 'AES-9002',
          'sell': 200.0,
          'buy': 120.0,
          'qty': 5,
        });
        // Print line at Rs 25 (list says Rs 20), product line at Rs 150
        // (stock sell says Rs 200) — both are per-invoice edits.
        await store.createInvoice(
          lines: [
            const InvoiceLine(
              kind: 'printing',
              name: 'B&W print L — Single',
              price: 25,
              qty: 2,
            ),
            InvoiceLine(
              kind: 'product',
              name: 'Test Notebook',
              price: 150,
              qty: 1,
              productId: stockId,
            ),
          ],
          paidNow: 200,
          pocket: 'Cash',
        );
        expect(store.printRateForService('B&W print L'), 20);
        expect(
          store.col('stock').firstWhere((p) => p['id'] == stockId)['sell'],
          200,
        );
        expect(
          store.col('stock').firstWhere((p) => p['id'] == stockId)['qty'],
          4,
        );
      },
    );
  });

  group('Store — Quick Sale Products maths', () {
    test('product sale: stock -qty, Cash +total, profit = (sell-buy)*qty; delete restores stock', () async {
      final store = await demoStore();
      await store.setCashOpening(0);
      final stockId = await store.add('stock', {
        'name': 'Test Marker',
        'code': 'AES-9003',
        'sell': 100.0,
        'buy': 60.0,
        'qty': 5,
      });
      final id = await store.createSale({
        'type': 'product',
        'desc': 'Test Marker',
        'customer': '',
        'phone': '',
        'amount': 200.0,
        'profit': 80.0,
        'qty': 2,
        'payment': 'Cash',
        'productId': stockId,
        'date': Ui.todayKey(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      await store.adjustStock(stockId, -2, sold: true);
      expect(
        store.col('stock').firstWhere((p) => p['id'] == stockId)['qty'],
        3,
      );
      expect(store.cashBalance, 200);
      expect(store.todayEarned(), 80);
      await store.deleteRecord('sales', id!);
      expect(
        store.col('stock').firstWhere((p) => p['id'] == stockId)['qty'],
        5,
      );
      expect(store.cashBalance, 0);
    });
  });

  group('Invoice page UI', () {
    testWidgets(
      'Load/Online buttons replace the bare note; + Custom + hint present',
      (tester) async {
        final store = await demoStore();
        await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
        await tester.pumpAndSettle();
        await scrollTo(tester, find.text('📱 Load'));
        expect(find.text('📱 Load'), findsOneWidget);
        expect(find.text('💸 Online'), findsOneWidget);
        expect(
          find.text('Load and Online are recorded on their own pages.'),
          findsOneWidget,
        );
        expect(find.textContaining('NOT invoice lines'), findsNothing);
        expect(find.text('+ Custom'), findsOneWidget);
        expect(
          find.textContaining(
            'Line prices are per-invoice only — changing one never changes',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Load button opens the Load form; Online button opens Online Transactions',
      (tester) async {
        final store = await demoStore();
        await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
        await tester.pumpAndSettle();
        await scrollTo(tester, find.text('📱 Load'));
        await tester.tap(find.text('📱 Load'));
        await tester.pumpAndSettle();
        expect(find.text('Load'), findsWidgets);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await scrollTo(tester, find.text('💸 Online'));
        await tester.tap(find.text('💸 Online'));
        await tester.pumpAndSettle();
        expect(find.text('Online Transactions'), findsWidgets);
      },
    );

    testWidgets('+ Custom adds a free-text line to the invoice', (
      tester,
    ) async {
      final store = await demoStore();
      await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('+ Custom'));
      await tester.tap(find.text('+ Custom'));
      await tester.pumpAndSettle();
      // Name prompt.
      expect(find.text('Custom line — item name'), findsOneWidget);
      final dialogField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogField, 'Urgent file work');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      // Price prompt.
      expect(find.text('Price — Urgent file work'), findsOneWidget);
      await tester.enterText(dialogField, '500');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      // Quantity prompt.
      expect(find.text('Quantity — Urgent file work'), findsOneWidget);
      await tester.enterText(dialogField, '2');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Urgent file work'), findsWidgets);
      expect(find.text('Rs 1,000'), findsWidgets);
    });

    testWidgets(
      'format picker: five formats; Thermal shows Thermal Print + Thermal PDF',
      (tester) async {
        final store = await demoStore();
        await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
        await tester.pumpAndSettle();
        // Default is Professional (full designed invoice).
        expect(find.text('Professional'), findsOneWidget);
        await tester.tap(find.text('Professional'));
        await tester.pumpAndSettle();
        expect(find.text('Classic'), findsWidgets);
        expect(find.text('Minimal'), findsWidgets);
        expect(find.text('Text'), findsWidgets);
        expect(find.text('Thermal'), findsWidgets);
        await tester.tap(find.text('Thermal').last);
        await tester.pumpAndSettle();
        expect(find.text('Thermal Print'), findsOneWidget);
        expect(find.text('Thermal PDF'), findsOneWidget);
      },
    );

    testWidgets(
      'Thermal Print with no printer says so and offers Thermal PDF',
      (tester) async {
        final store = await demoStore();
        await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Professional'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Thermal').last);
        await tester.pumpAndSettle();
        // The Thermal buttons sit at the bottom of the (tall) receipt
        // preview — scroll the invoice form to them before tapping.
        await scrollTo(tester, find.text('Thermal Print'));
        await tester.tap(find.text('Thermal Print'));
        await tester.pumpAndSettle();
        expect(
          find.text('No thermal printer paired — use Thermal PDF instead.'),
          findsOneWidget,
        );
        expect(find.text('Thermal PDF'), findsWidgets);
      },
    );
  });

  group('Quick Sale — Products tile', () {
    testWidgets('Quick Sale tab has a 5th tile Products that opens the form', (
      tester,
    ) async {
      final store = await demoStore();
      await tester.pumpWidget(wrapStore(store, InvoicePage(store: store)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quick Sale'));
      await tester.pumpAndSettle();
      await tapQuickTile(tester, 'Products');
      expect(find.text('Quick Sale — Products'), findsOneWidget);
      expect(find.text('Search product / code'), findsOneWidget);
    });

    testWidgets(
      'Products form refuses qty above stock and saves a valid sale',
      (tester) async {
        final store = await demoStore();
        final stockId = await store.add('stock', {
          'name': 'Test Marker',
          'code': 'AES-9003',
          'sell': 100.0,
          'buy': 60.0,
          'qty': 5,
        });
        await tester.pumpWidget(
          wrapStore(store, QuickProductFormPage(store: store)),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Marker');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Test Marker'));
        await tester.pumpAndSettle();
        // Qty 9 > stock 5: Save is disabled and the warning shows.
        final qtyField = find.byType(TextField).at(1);
        await tester.enterText(qtyField, '9');
        await tester.pumpAndSettle();
        expect(find.textContaining('Not enough stock'), findsWidgets);
        final saveBtn = find.widgetWithText(FilledButton, 'Save');
        expect(tester.widget<FilledButton>(saveBtn).onPressed, isNull);
        expect(store.col('sales'), isEmpty);
        // Qty 2: saves, stock drops to 3, Cash +200.
        await tester.enterText(qtyField, '2');
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(
          store.col('stock').firstWhere((p) => p['id'] == stockId)['qty'],
          3,
        );
        expect(store.cashBalance, 200);
        expect(store.col('sales').length, 1);
        expect(store.col('sales').first['type'], 'product');
      },
    );
  });

  group('Printing tab price list', () {
    testWidgets(
      'price list grouped Photo / Colour / Black & White with prices; no Scanning',
      (tester) async {
        final store = await demoStore();
        await tester.pumpWidget(wrapStore(store, PrintingPage(store: store)));
        await tester.pumpAndSettle();
        expect(find.text('Printing price list'), findsOneWidget);
        expect(find.text('Photo'), findsWidgets);
        expect(find.text('Colour'), findsWidgets);
        expect(find.text('Black & White'), findsOneWidget);
        expect(find.text('4*6 Photo Printing'), findsOneWidget);
        expect(find.text('B&W print L'), findsOneWidget);
        expect(find.text('Rs 20'), findsWidgets);
        expect(find.text('Rs 80'), findsWidgets);
        expect(find.text('Scanning'), findsNothing);
        expect(find.textContaining('Tap a price to edit it'), findsOneWidget);
      },
    );
  });

  group('Services list — non-printing only', () {
    testWidgets('CV Designing shows; printing services do not', (tester) async {
      final store = await demoStore();
      await tester.pumpWidget(wrapStore(store, ServicesScreen(store: store)));
      await tester.pumpAndSettle();
      expect(find.text('CV Designing'), findsOneWidget);
      expect(find.text('B&W print L'), findsNothing);
      expect(find.text('Photocopy'), findsNothing);
      expect(
        find.textContaining('Printing services live on the Printing tab'),
        findsOneWidget,
      );
    });
  });

  group('StoreScope regression — new pushed pages', () {
    testWidgets('shell shortcut -> Invoice -> Quick Sale -> Products renders', (
      tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: ShopShell(demo: true)));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(ListTile, 'New Sale (Invoice)');
      await tester.scrollUntilVisible(
        tile,
        300,
        scrollable: find
            .descendant(
              of: find.byType(HomeScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('New Sale — Invoice'), findsOneWidget);
      await tester.tap(find.text('Quick Sale'));
      await tester.pumpAndSettle();
      await tapQuickTile(tester, 'Products');
      expect(find.text('Quick Sale — Products'), findsOneWidget);
    });
  });
}
