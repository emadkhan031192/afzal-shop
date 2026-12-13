import 'package:afzal_shop_app/core/firebase_ready.dart';
import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// v1.1.0+9 — delete / customer-return / sync + web-vs-app convergence.
///
/// Reproduced here, all failed before the fix:
///  1. App delete of an invoice-linked sale removed ONLY the history row
///     ("Money stays with the invoice") — Cash/Profit never moved. The
///     user's Rs 1,000 custom "lock" sale is exactly this case.
///  2. App delete of a WEB-created product sale reversed nothing: the web
///     sale has no invoiceNo/productId fields, so the ledger lookup
///     (recordId/ref == id) and the stock restore (productId) both miss.
///  3. Cross-shape ledger blindness: the app counts only app-shaped rows
///     (cashDelta/profitDelta); web-shaped rows (cash/profit) are
///     invisible to Cash/Profit/Reports — the Rs 2,600 web-vs-app gap
///     (web Cash 9,800 vs app Cash 12,400, both "Synced", 13-Dec-2026).
///  4. Customer return with the product gone from Stock silently drops
///     the qty instead of recording it back.
///  5. No "Saving…" sync state: the pill says Synced while a write is
///     still in flight (it only ever showed Synced/Offline/Failed).
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  String today() => Ui.todayKey();

  Map<String, dynamic> webLedgerRow({
    required String id,
    required String cat,
    required double amount,
    required double cash,
    required double profit,
    required String invoiceNo,
  }) => {
    'id': id,
    'kind': 'sale',
    'cat': cat,
    'date': today(),
    'ts': 1,
    'amount': amount,
    'cash': cash,
    'load': 0,
    'acct': 0,
    'profit': profit,
    'udhar': 0,
    'company': '',
    'account': '',
    'pocket': 'Cash',
    'customer': 'Walk-in',
    'phone': '',
    'invoiceNo': invoiceNo,
    'note': 'Invoice $invoiceNo — $cat',
    'ref': '',
    'recordId': '',
  };

  group('delete reverses everything (user figures: 3360 / 2990)', () {
    test('invoice-linked custom sale: delete CST lock 1000 -> Cash -1000, '
        'profit -1000, line leaves the invoice', () async {
      final store = await demoStore();
      await store.setCashOpening(0);
      // App-shaped invoice + sale + group ledger row, as createInvoice writes.
      store.applyRemoteSnapshot({
        'sales': [
          {
            'id': 'CST-lock',
            'type': 'custom',
            'desc': 'lock',
            'customer': 'Walk-in',
            'phone': '',
            'amount': 1000.0,
            'profit': 1000.0,
            'payment': 'Cash',
            'invoice': 'INV-A',
            'invoiceNo': 'INV-A',
            'date': today(),
            'ts': 1,
          },
        ],
        'invoices': [
          {
            'id': 'INV-A',
            'number': 'INV-A',
            'customer': 'Walk-in',
            'phone': '',
            'lines': [
              {
                'kind': 'custom',
                'name': 'lock',
                'price': 1000.0,
                'qty': 1,
                'total': 1000.0,
              },
            ],
            'subtotal': 1000.0,
            'total': 1000.0,
            'paid': 1000.0,
            'due': 0.0,
            'pocket': 'Cash',
            'date': today(),
            'ts': 1,
          },
        ],
        'moneyTxns': [
          {
            'id': 'txn-A',
            'kind': 'sale',
            'cat': 'sales',
            'date': today(),
            'ts': 1,
            'cashDelta': 1000.0,
            'loadDelta': <String, double>{},
            'accountDelta': <String, double>{},
            'profitDelta': 1000.0,
            'amount': 1000.0,
            'udhar': 0.0,
            'account': '',
            'pocket': 'Cash',
            'ref': 'INV-INV-A',
            'invoiceNo': 'INV-A',
            'customer': 'Walk-in',
            'phone': '',
            'desc': 'Invoice INV-A — sales',
          },
        ],
      });
      expect(store.cashBalance, 1000);
      expect(store.earnedOn(today()), 1000);
      await store.deleteRecord('sales', 'CST-lock');
      expect(store.col('sales').any((s) => s['id'] == 'CST-lock'), isFalse);
      expect(store.cashBalance, 0, reason: 'delete must reverse the Cash leg');
      expect(
        store.earnedOn(today()),
        0,
        reason: 'delete must reverse the Profit leg',
      );
      expect(
        store.moneyTxns.any((t) => t['id'] == 'txn-A'),
        isFalse,
        reason: 'fully-reversed group row is removed, not left as a stub',
      );
      final inv = store
          .col('invoices')
          .firstWhere(
            (v) => (v['number'] as String?) == 'INV-A',
            orElse: () => <String, dynamic>{},
          );
      final lines = (inv['lines'] as List?) ?? [];
      expect(
        lines,
        isEmpty,
        reason:
            'the deleted line leaves the invoice, or the self-heal '
            're-posts its money from the surviving line',
      );
    });

    test(
      'WEB-created product sale deleted in the app: money + stock reverse',
      () async {
        final store = await demoStore();
        await store.setCashOpening(0);
        store.applyRemoteSnapshot({
          'stock': [
            {
              'id': 'st-cover',
              'name': 'Phone Cover',
              'code': 'AES-1001',
              'buy': 185.0,
              'sell': 300.0,
              'qty': 8,
            },
          ],
          'sales': [
            {
              'id': 'PROD-1',
              'type': 'product',
              'desc': 'Phone Cover',
              'customer': 'Walk-in',
              'phone': '',
              'amount': 300.0,
              'profit': 115.0,
              'date': today(),
              'ts': 2,
              // Web shape: stock link lives in items[], no invoiceNo/productId.
              'items': [
                {
                  'id': 'st-cover',
                  'name': 'Phone Cover',
                  'price': 300.0,
                  'buy': 185.0,
                  'qty': 1,
                  'cat': 'product',
                },
              ],
            },
          ],
          'invoices': [
            {
              'id': 'INV-B1',
              'number': 'INV-B1',
              'customer': 'Walk-in',
              'phone': '',
              'items': [
                {
                  'id': 'st-cover',
                  'name': 'Phone Cover',
                  'cat': 'product',
                  'price': 300.0,
                  'buy': 185.0,
                  'qty': 1,
                  'total': 300.0,
                },
              ],
              'subtotal': 300.0,
              'total': 300.0,
              'paid': 300.0,
              'due': 0.0,
              'pocket': 'Cash',
              'date': today(),
              'ts': 2,
            },
          ],
          'moneyTxns': [
            webLedgerRow(
              id: 'txn-B1',
              cat: 'sales',
              amount: 300,
              cash: 300,
              profit: 115,
              invoiceNo: 'INV-B1',
            ),
          ],
        });
        expect(store.cashBalance, 300);
        await store.deleteRecord('sales', 'PROD-1');
        expect(store.cashBalance, 0, reason: 'Cash leg must reverse');
        expect(store.earnedOn(today()), 0, reason: 'Profit leg must reverse');
        expect(
          store.col('stock').firstWhere((s) => s['id'] == 'st-cover')['qty'],
          9,
          reason: 'customer return: stock +1 back',
        );
      },
    );

    test('customer return with the product gone from Stock: qty is '
        'recorded back, not dropped', () async {
      final store = await demoStore();
      await store.setCashOpening(0);
      store.applyRemoteSnapshot({
        'stock': [],
        'sales': [
          {
            'id': 'PROD-1',
            'type': 'product',
            'desc': 'Phone Cover',
            'customer': 'Walk-in',
            'phone': '',
            'amount': 300.0,
            'profit': 115.0,
            'productId': 'st-cover',
            'qty': 1,
            'date': today(),
            'ts': 2,
          },
        ],
        'moneyTxns': [
          {
            'id': 'txn-B1',
            'kind': 'sale',
            'cat': 'sales',
            'date': today(),
            'ts': 2,
            'cashDelta': 300.0,
            'loadDelta': <String, double>{},
            'accountDelta': <String, double>{},
            'profitDelta': 115.0,
            'amount': 300.0,
            'udhar': 0.0,
            'account': '',
            'pocket': 'Cash',
            'ref': 'SL-PROD-1',
            'recordId': 'PROD-1',
            'customer': 'Walk-in',
            'phone': '',
            'desc': 'Phone Cover',
          },
        ],
      });
      await store.deleteRecord('sales', 'PROD-1');
      final back = store
          .col('stock')
          .where((s) => (s['id'] as String?) == 'st-cover');
      expect(
        back,
        isNotEmpty,
        reason: 'the returned product is re-created in Stock',
      );
      expect(back.first['qty'], 1);
      expect(back.first['name'], 'Phone Cover');
    });
  });

  group('web-vs-app gap: same ledger, same totals', () {
    test('web-shaped ledger rows count in the app: base 9800 + web legs '
        '2600 = Cash 12400, Total 14400', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setLoadOpening('Jazz', 2000);
      store.applyRemoteSnapshot({
        'moneyTxns': [
          webLedgerRow(
            id: 'txn-webdec',
            cat: 'sales',
            amount: 2600,
            cash: 2600,
            profit: 1000,
            invoiceNo: 'INV-WEBDEC',
          ),
        ],
      });
      expect(store.cashBalance, 12400);
      expect(store.loadTotal(), 2000);
      expect(store.totalMoneyNow(), 14400);
      expect(store.earnedOn(today()), 1000);
    });

    test(
      'mixed-shape ledger: web leg + app leg both count, never twice',
      () async {
        final store = await demoStore();
        await store.setCashOpening(9800);
        await store.setLoadOpening('Jazz', 2000);
        // One row carrying BOTH shapes (dual-written): must count once.
        store.applyRemoteSnapshot({
          'moneyTxns': [
            {
              'id': 'txn-dual',
              'kind': 'sale',
              'cat': 'sales',
              'date': today(),
              'ts': 1,
              'amount': 500.0,
              'cash': 500.0,
              'cashDelta': 500.0,
              'profit': 500.0,
              'profitDelta': 500.0,
              'load': 0,
              'loadDelta': <String, double>{},
              'acct': 0,
              'accountDelta': <String, double>{},
              'udhar': 0.0,
              'company': '',
              'account': '',
              'pocket': 'Cash',
              'invoiceNo': 'INV-DUAL',
            },
          ],
        });
        expect(store.cashBalance, 10300);
        expect(store.earnedOn(today()), 500);
      },
    );
  });

  group('sync pill honesty', () {
    test('Saving state exists while a write is in flight', () {
      expect(
        syncStatusFor(
          demo: false,
          firebaseReady: true,
          everSynced: true,
          lastSyncFailed: false,
          pendingWrites: 1,
        ),
        SyncStatus.saving,
      );
      expect(
        syncStatusFor(
          demo: false,
          firebaseReady: true,
          everSynced: true,
          lastSyncFailed: false,
          pendingWrites: 0,
        ),
        SyncStatus.synced,
      );
    });
  });
}
