import 'package:afzal_shop_app/core/money.dart';
import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// App v1.1.0+10 — port of web v16.1b (delete fix) + v16.1c (Pakistan
/// date) + v16.1d (time display) + v16.1e (audit fixes 2–10) + Price
/// Check. Every test below mirrors the web's smoke-test figures.
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  String today() => Ui.todayKey();

  group('v16.1c — Pakistan date (Asia/Karachi, UTC+5)', () {
    test('00:03 PKT 13 Dec is dated 2026-12-13, not 12 Dec (UTC)', () {
      // 19:03 UTC Sat 12 Dec == 00:03 PKT Sun 13 Dec.
      expect(Ui.pkDateKeyOf(DateTime.utc(2026, 12, 12, 19, 3)), '2026-12-13');
    });

    test('04:59 PKT 13 Dec is still 13 Dec; 05:00 PKT is 13 Dec', () {
      expect(Ui.pkDateKeyOf(DateTime.utc(2026, 12, 12, 23, 59)), '2026-12-13');
      expect(Ui.pkDateKeyOf(DateTime.utc(2026, 12, 13, 0)), '2026-12-13');
    });

    test('22:00 PKT 12 Dec stays 2026-12-12', () {
      expect(Ui.pkDateKeyOf(DateTime.utc(2026, 12, 12, 17)), '2026-12-12');
    });

    test('00:30 PKT 1 Dec is 2026-12-01 (month boundary, not Nov)', () {
      expect(Ui.pkDateKeyOf(DateTime.utc(2026, 11, 30, 19, 30)), '2026-12-01');
    });

    test('00:30 PKT 1 Jan 2027 is 2027-01-01 (year boundary)', () {
      expect(Ui.pkDateKeyOf(DateTime.utc(2026, 12, 31, 19, 30)), '2027-01-01');
    });

    test('todayKey/monthKey are PKT dates, not UTC/local dates', () {
      final pk = Ui.nowPk();
      expect(today(), Ui.dateKeyOf(pk));
      expect(
        Ui.monthKey(),
        '${pk.year}-${pk.month.toString().padLeft(2, '0')}',
      );
    });

    test('month range label is dynamic: "This month (1–13 Dec)"', () {
      expect(Ui.monthRangeLabel('2026-12-13'), 'This month (1–13 Dec)');
      expect(Ui.monthRangeLabel('2026-12-01'), 'This month (1–1 Dec)');
    });
  });

  group('v16.1d — PKT time display (12-hour AM/PM)', () {
    test('00:03 PKT is 12:03 AM; 14:30 PKT is 02:30 PM', () {
      expect(Ui.pkTimeStr(DateTime.utc(2026, 12, 12, 19, 3)), '12:03 AM');
      expect(Ui.pkTimeStr(DateTime.utc(2026, 12, 13, 9, 30)), '02:30 PM');
    });

    test('noon is 12:00 PM, midnight is 12:00 AM', () {
      expect(Ui.pkTimeStr(DateTime.utc(2026, 12, 13, 7)), '12:00 PM');
      expect(Ui.pkTimeStr(DateTime.utc(2026, 12, 12, 19)), '12:00 AM');
    });

    test('saved ts renders its own time; no ts renders nothing', () {
      final ts = DateTime.utc(2026, 12, 12, 21, 15).millisecondsSinceEpoch;
      expect(Ui.pkTimeOfTs(ts), '02:15 AM');
      expect(Ui.pkTimeOfTs(null), '');
      expect(Ui.pkTimeOfTs(0), '');
    });

    test('date-time label is "13 Dec 2026 · 12:03 AM"', () {
      expect(
        Ui.pkDateTimeLabel(DateTime.utc(2026, 12, 12, 19, 3)),
        '13 Dec 2026 · 12:03 AM',
      );
    });
  });

  group('v16.1b — delete reverses invoice-less Quick Sale money + stock', () {
    Future<ShopStore> seededStore() async {
      final store = await demoStore();
      await store.setCashOpening(8850);
      await store.setLoadOpening('Jazz', 2000);
      return store;
    }

    test('delete Rs 100 print + Rs 350 product: Total 11300 -> 10850, '
        'Cash 9300 -> 8850, stock restored', () async {
      final store = await seededStore();
      final pid = await store.add('stock', {
        'name': 'Test Pen',
        'brand': '',
        'cat': 'Stationery',
        'desc': '',
        'buy': 0.0,
        'sell': 350.0,
        'qty': 5,
        'imei': '',
        'code': 'AES-1001',
      });
      final saleId = await store.createSale({
        'type': 'product',
        'desc': 'Test Pen',
        'customer': '',
        'phone': '',
        'amount': 350.0,
        'profit': 350.0,
        'qty': 1,
        'payment': 'Cash',
        'productId': pid,
        'date': today(),
        'ts': 1,
      });
      await store.adjustStock(pid, -1, sold: true);
      await store.quickPrint(
        type: 'Photocopy',
        pages: 10,
        amount: 100,
        source: 'Quick Sale',
      );
      expect(store.cashBalance, 9300);
      expect(store.totalMoneyNow(), 11300);
      expect(store.monthRevenue(), 450);
      final stock = store.col('stock').firstWhere((p) => p['id'] == pid);
      expect(stock['qty'], 4);
      final printSale = store
          .col('sales')
          .firstWhere((s) => s['type'] == 'printing');
      await store.deleteRecord('sales', printSale['id'] as String);
      expect(store.cashBalance, 9200);
      expect(store.totalMoneyNow(), 11200);
      await store.deleteRecord('sales', saleId!);
      expect(store.cashBalance, 8850);
      expect(store.totalMoneyNow(), 10850);
      expect(store.monthRevenue(), 0);
      expect(store.col('stock').firstWhere((p) => p['id'] == pid)['qty'], 5);
    });

    test('delete survives reload + self-heal: nothing comes back', () async {
      final store = await seededStore();
      final pid = await store.add('stock', {
        'name': 'Test Pen',
        'brand': '',
        'cat': 'Stationery',
        'desc': '',
        'buy': 0.0,
        'sell': 350.0,
        'qty': 5,
        'imei': '',
        'code': 'AES-1001',
      });
      final saleId = await store.createSale({
        'type': 'product',
        'desc': 'Test Pen',
        'customer': '',
        'phone': '',
        'amount': 350.0,
        'profit': 350.0,
        'qty': 1,
        'payment': 'Cash',
        'productId': pid,
        'date': today(),
        'ts': 1,
      });
      await store.adjustStock(pid, -1, sold: true);
      await store.deleteRecord('sales', saleId!);
      await store.moneySelfHeal();
      expect(store.cashBalance, 8850);
      expect(store.totalMoneyNow(), 10850);
      // Simulate a reload from the server snapshot (deleted rows gone).
      final snap = {for (final c in kCollections) c: List.of(store.col(c))};
      store.applyRemoteSnapshot(snap);
      await store.moneySelfHeal();
      expect(store.cashBalance, 8850);
      expect(store.totalMoneyNow(), 10850);
      expect(store.col('sales'), isEmpty);
    });

    test('self-heal prunes an orphan SL- ledger row by direct link', () async {
      final store = await seededStore();
      // A ledger row whose sale is gone: direct recordId / SL- ref,
      // no invoice — the old heal kept it ("unlinked sale rows KEPT").
      store.applyRemoteSnapshot({
        'moneyTxns': [
          {
            'id': 'txn-orphan',
            'kind': 'sale',
            'cat': 'sales',
            'date': today(),
            'ts': 1,
            'cashDelta': 350.0,
            'loadDelta': <String, double>{},
            'accountDelta': <String, double>{},
            'profitDelta': 350.0,
            'amount': 350.0,
            'udhar': 0.0,
            'ref': 'SL-gone-sale',
            'recordId': 'gone-sale',
            'invoiceNo': '',
            'company': '',
            'account': '',
            'pocket': 'Cash',
            'customer': '',
            'phone': '',
            'desc': 'orphan',
          },
        ],
      });
      expect(store.cashBalance, 8850 + 350);
      final heal = await store.moneySelfHeal();
      expect(heal['pruned'], greaterThan(0));
      expect(store.col('moneyTxns'), isEmpty);
      expect(store.cashBalance, 8850);
    });
  });

  group('v16.1e fix 2 — Udhar online Send posts NO cash leg', () {
    test('Udhar Send 5000: Cash +0, Easypaisa -5000, Balance Due +5050; '
        'delete reverses all', () async {
      final store = await demoStore();
      await store.setOnlineOpening('Easypaisa', 5000);
      expect(store.cashBalance, 0);
      final number = await store.createInvoice(
        lines: [
          const InvoiceLine(
            kind: 'online',
            name: 'Easypaisa Send',
            price: 50,
            txnAmount: 5000,
          ),
        ],
        paidNow: 0,
        pocket: 'Udhar',
        customer: 'Test Customer',
        phone: '03000000000',
      );
      expect(store.cashBalance, 0);
      expect(store.onlineBalance('Easypaisa'), 0);
      expect(store.totalMoneyNow(), 0);
      final cust = store.col('customers').first;
      expect((cust['balance'] as num).toDouble(), 5050);
      final inv = store
          .col('invoices')
          .firstWhere((i) => i['number'] == number);
      expect((inv['udharExtra'] as num).toDouble(), 5000);
      // Delete the invoice: everything returns.
      await store.deleteRecord('invoices', inv['id'] as String);
      expect(store.cashBalance, 0);
      expect(store.onlineBalance('Easypaisa'), 5000);
      expect(store.totalMoneyNow(), 5000);
      expect((store.col('customers').first['balance'] as num).toDouble(), 0);
      expect(store.col('moneyTxns'), isEmpty);
    });

    test('create+delete cycle never drives Balance Due negative', () async {
      final store = await demoStore();
      await store.setOnlineOpening('Easypaisa', 5000);
      for (var i = 0; i < 2; i++) {
        final number = await store.createInvoice(
          lines: [
            const InvoiceLine(
              kind: 'online',
              name: 'Easypaisa Send',
              price: 50,
              txnAmount: 5000,
            ),
          ],
          paidNow: 0,
          pocket: 'Udhar',
          customer: 'Test Customer',
          phone: '03000000000',
        );
        final inv = store
            .col('invoices')
            .firstWhere((i) => i['number'] == number);
        await store.deleteRecord('invoices', inv['id'] as String);
      }
      expect((store.col('customers').first['balance'] as num).toDouble(), 0);
      expect(store.onlineBalance('Easypaisa'), 5000);
    });
  });

  group('v16.1e fix 4 — ONE fee store (etRates)', () {
    test('legacy money[onlineRates] migrates once into etRates', () async {
      final store = ShopStore(demo: true);
      store.money['onlineRates'] = {'send': 15.0, 'withdraw': 25.0};
      await store.init();
      expect(store.etRateFor('send'), 15);
      expect(store.etRateFor('withdraw'), 25);
      // The mirror follows the one store afterwards.
      expect(store.money['onlineRates'], {'send': 15.0, 'withdraw': 25.0});
    });

    test('setEtRates drives recordOnlineTxn + invoice online fees', () async {
      final store = await demoStore();
      await store.setOnlineOpening('Easypaisa', 10000);
      await store.setEtRates(send: 15, withdraw: 25);
      final fee = await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'send',
        amount: 1000,
      );
      expect(fee, 15);
      final fee2 = await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'withdraw',
        amount: 1000,
      );
      expect(fee2, 25);
    });
  });

  group('v16.1e fix 5 — cash floor refuses Cash below zero', () {
    test('Buy Load 5000 with Cash 1000 is refused, Cash stays 1000', () async {
      final store = await demoStore();
      await store.setCashBalance(1000);
      expect(
        () => store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Not enough in Cash — you have Rs 1,000'),
          ),
        ),
      );
      expect(store.cashBalance, 1000);
      expect(store.col('loadTxns'), isEmpty);
      expect(store.col('moneyTxns'), isEmpty);
    });

    test('Rs 3000 cash expense with Cash 1000 is refused', () async {
      final store = await demoStore();
      await store.setCashBalance(1000);
      expect(
        () => store.addExpensePocket(
          desc: 'Shop rent',
          amount: 3000,
          pocket: 'Cash',
        ),
        throwsA(isA<StateError>()),
      );
      expect(store.cashBalance, 1000);
      expect(store.col('expenses'), isEmpty);
    });

    test('Withdraw that Cash cannot cover is refused', () async {
      final store = await demoStore();
      await store.setCashBalance(100);
      await store.setOnlineOpening('Easypaisa', 5000);
      expect(
        () => store.recordOnlineTxn(
          account: 'Easypaisa',
          kind: 'withdraw',
          amount: 1000,
        ),
        throwsA(isA<StateError>()),
      );
      expect(store.cashBalance, 100);
      expect(store.onlineBalance('Easypaisa'), 5000);
    });

    test('invoice withdraw line that Cash cannot cover is refused '
        'before anything is saved', () async {
      final store = await demoStore();
      await store.setCashBalance(100);
      await store.setOnlineOpening('Easypaisa', 5000);
      expect(
        () => store.createInvoice(
          lines: [
            const InvoiceLine(
              kind: 'online',
              name: 'Easypaisa Withdraw',
              price: 20,
              txnAmount: 1000,
            ),
          ],
          paidNow: 20,
          pocket: 'Cash',
        ),
        throwsA(isA<StateError>()),
      );
      expect(store.col('invoices'), isEmpty);
      expect(store.col('moneyTxns'), isEmpty);
      expect(store.cashBalance, 100);
    });
  });

  group('v16.1e fix 6 — double-save guard + invoice numbers', () {
    test(
      'same idempotency key twice: one invoice, money posted once',
      () async {
        final store = await demoStore();
        const lines = [InvoiceLine(kind: 'custom', name: 'lock', price: 1000)];
        final n1 = await store.createInvoice(
          lines: lines,
          paidNow: 1000,
          pocket: 'Cash',
          idempotencyKey: 'save-1',
        );
        final n2 = await store.createInvoice(
          lines: lines,
          paidNow: 1000,
          pocket: 'Cash',
          idempotencyKey: 'save-1',
        );
        expect(n2, n1);
        expect(store.col('invoices').length, 1);
        expect(store.col('moneyTxns').length, 1);
        expect(store.cashBalance, 1000);
      },
    );

    test(
      'same idempotency key twice: one Quick Sale, money posted once',
      () async {
        final store = await demoStore();
        final id1 = await store.createSale({
          'type': 'service',
          'desc': 'CV Design',
          'amount': 500.0,
          'profit': 500.0,
          'payment': 'Cash',
          'date': today(),
          'ts': 1,
        }, idempotencyKey: 'qs-1');
        final id2 = await store.createSale({
          'type': 'service',
          'desc': 'CV Design',
          'amount': 500.0,
          'profit': 500.0,
          'payment': 'Cash',
          'date': today(),
          'ts': 1,
        }, idempotencyKey: 'qs-1');
        expect(id2, id1);
        expect(store.col('sales').length, 1);
        expect(store.col('moneyTxns').length, 1);
        expect(store.cashBalance, 500);
      },
    );

    test('invoice numbers come from max-used+1 (no collisions)', () async {
      final store = await demoStore();
      const lines = [InvoiceLine(kind: 'custom', name: 'a', price: 10)];
      final n1 = await store.createInvoice(
        lines: lines,
        paidNow: 10,
        pocket: 'Cash',
      );
      final n2 = await store.createInvoice(
        lines: lines,
        paidNow: 10,
        pocket: 'Cash',
      );
      expect(n1, isNot(n2));
      expect(n1, endsWith('-001'));
      expect(n2, endsWith('-002'));
      // A hand-stamped INV-...-007 forces the next number to 008.
      await store.add('invoices', {
        'number': 'INV-${today()}-007',
        'customer': '',
        'phone': '',
        'lines': [],
        'items': [],
        'subtotal': 0.0,
        'total': 0.0,
        'paid': 0.0,
        'due': 0.0,
        'pocket': 'Cash',
        'date': today(),
        'ts': 1,
      });
      final n3 = await store.createInvoice(
        lines: lines,
        paidNow: 10,
        pocket: 'Cash',
      );
      expect(n3, endsWith('-008'));
    });
  });

  group('v16.1e fix 7 — delete-path gaps', () {
    test('print-delete drops the invoice line and shrinks the bill', () async {
      final store = await demoStore();
      final number = await store.createInvoice(
        lines: [
          const InvoiceLine(
            kind: 'printing',
            name: 'Photocopy',
            price: 10,
            qty: 5,
          ),
        ],
        paidNow: 50,
        pocket: 'Cash',
      );
      expect(store.cashBalance, 50);
      final job = store.col('printing').first;
      await store.deleteRecord('printing', job['id'] as String);
      final inv = store
          .col('invoices')
          .firstWhere((i) => i['number'] == number);
      expect((inv['lines'] as List), isEmpty);
      expect((inv['total'] as num).toDouble(), 0);
      expect((inv['paid'] as num).toDouble(), 0);
      expect((inv['due'] as num).toDouble(), 0);
      expect(store.cashBalance, 0);
      expect(store.col('moneyTxns'), isEmpty);
      expect(store.col('sales'), isEmpty);
    });

    test(
      'invoice delete also removes SL- ledger rows for linked sales',
      () async {
        final store = await demoStore();
        final number = await store.createInvoice(
          lines: [const InvoiceLine(kind: 'custom', name: 'lock', price: 1000)],
          paidNow: 1000,
          pocket: 'Cash',
        );
        // A legacy SL- row for the invoice's sale (old heal backfill).
        final sale = store.col('sales').first;
        store.applyRemoteSnapshot({
          'moneyTxns': [
            ...store.col('moneyTxns'),
            {
              'id': 'txn-sl-legacy',
              'kind': 'sale',
              'cat': 'sales',
              'date': today(),
              'ts': 2,
              'cashDelta': 1000.0,
              'loadDelta': <String, double>{},
              'accountDelta': <String, double>{},
              'profitDelta': 1000.0,
              'amount': 1000.0,
              'udhar': 0.0,
              'ref': 'SL-${sale['id']}',
              'recordId': sale['id'],
              'invoiceNo': '',
              'company': '',
              'account': '',
              'pocket': 'Cash',
              'customer': '',
              'phone': '',
              'desc': 'legacy SL row',
            },
          ],
        });
        final inv = store
            .col('invoices')
            .firstWhere((i) => i['number'] == number);
        await store.deleteRecord('invoices', inv['id'] as String);
        expect(store.col('moneyTxns'), isEmpty);
        expect(store.cashBalance, 0);
      },
    );

    test('RCH backfill rebuilds from the invoice paid share, not the '
        'full amount', () async {
      final store = await demoStore();
      await store.setLoadOpening('Jazz', 5000);
      final number = await store.createInvoice(
        lines: [
          const InvoiceLine(
            kind: 'recharge',
            name: 'Jazz Recharge',
            price: 1000,
            provider: 'Jazz',
          ),
        ],
        paidNow: 400,
        pocket: 'Cash',
      );
      // The create posted cash 400 (paid share) for the RCH row.
      var rchRow = store
          .col('moneyTxns')
          .firstWhere((t) => (t['kind'] as String?) == 'load_sell');
      expect((rchRow['cashDelta'] as num).toDouble(), 400);
      expect((rchRow['udhar'] as num).toDouble(), 600);
      // Lose the ledger row; the heal must rebuild it from the invoice.
      await store.remove('moneyTxns', rchRow['id'] as String);
      final heal = await store.moneySelfHeal();
      expect(heal['backfilled'], greaterThan(0));
      rchRow = store
          .col('moneyTxns')
          .firstWhere((t) => (t['kind'] as String?) == 'load_sell');
      expect((rchRow['cashDelta'] as num).toDouble(), 400);
      expect((rchRow['udhar'] as num).toDouble(), 600);
      expect(
        store
            .col('invoices')
            .firstWhere((i) => i['number'] == number)['number'],
        number,
      );
    });

    test('RCH backfill skips when the invoice has no recharge lines', () async {
      final store = await demoStore();
      final number = await store.createInvoice(
        lines: [const InvoiceLine(kind: 'custom', name: 'lock', price: 1000)],
        paidNow: 1000,
        pocket: 'Cash',
      );
      // A stray RCH sale pointing at that invoice (no recharge lines).
      await store.add('sales', {
        'id': 'RCH-stray',
        'type': 'recharge',
        'desc': 'Jazz Rs 1000',
        'customer': '',
        'phone': '',
        'amount': 1000.0,
        'profit': 10.0,
        'network': 'Jazz',
        'payment': 'Cash',
        'invoice': number,
        'invoiceNo': number,
        'date': today(),
        'ts': 1,
      });
      final heal = await store.moneySelfHeal();
      expect(
        store
            .col('moneyTxns')
            .where((t) => (t['ref'] as String?) == 'RCH-stray'),
        isEmpty,
      );
      expect(heal['backfilled'], 0);
    });
  });

  group('v16.1e fix 8 — Clear All safety + restore', () {
    test('clearAll returns true, zeroes everything, resets rates', () async {
      final store = await demoStore();
      await store.setCashBalance(5000);
      await store.setEtRates(send: 15, withdraw: 25);
      await store.createSale({
        'type': 'service',
        'desc': 'CV',
        'amount': 500.0,
        'profit': 500.0,
        'payment': 'Cash',
        'date': today(),
        'ts': 1,
      });
      final ok = await store.clearAllShopData();
      expect(ok, true);
      expect(store.cashBalance, 0);
      expect(store.totalMoneyNow(), 0);
      expect(store.col('sales'), isEmpty);
      expect(store.col('moneyTxns'), isEmpty);
      expect(store.etRateFor('send'), 10);
      expect(store.etRateFor('withdraw'), 20);
      expect(store.col('onlineAccounts').length, 4);
    });

    test('restore returns true and respects tombstones (deleted rows '
        'stay deleted)', () async {
      final store = await demoStore();
      await store.setCashBalance(1000);
      final saleId = await store.createSale({
        'type': 'service',
        'desc': 'CV',
        'amount': 500.0,
        'profit': 500.0,
        'payment': 'Cash',
        'date': today(),
        'ts': 1,
      });
      final backup = store.exportJson();
      await store.deleteRecord('sales', saleId!);
      expect(store.cashBalance, 1000);
      final ok = await store.restoreJson(backup);
      expect(ok, true);
      // The backup contains the sale, but it was deleted after the
      // backup — the tombstone wins, it must not come back.
      expect(store.col('sales'), isEmpty);
      expect(store.cashBalance, 1000);
      expect(store.restorePending, false);
    });
  });

  group('v16.1e fix 9 — Revenue vs Turnover split', () {
    test(
      'Buy Load 5000/5120 (Cash 9800, Load 2000): Revenue +0, '
      'Turnover +5000, Earned +120, Cash 4800, Load 7120, Total 11920',
      () async {
        final store = await demoStore();
        await store.setCashOpening(9800);
        await store.setLoadOpening('Jazz', 2000);
        expect(store.totalMoneyNow(), 11800);
        await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
        expect(store.revenueOn(today()), 0);
        expect(store.monthRevenue(), 0);
        expect(store.turnoverOn(today()), 5000);
        expect(store.monthTurnover(), 5000);
        expect(store.todayEarned(), 120);
        expect(store.cashBalance, 4800);
        expect(store.loadBalance('Jazz'), 7120);
        expect(store.totalMoneyNow(), 11920);
      },
    );

    test('a real sale counts in Revenue, not in Turnover', () async {
      final store = await demoStore();
      await store.createSale({
        'type': 'service',
        'desc': 'CV',
        'amount': 500.0,
        'profit': 500.0,
        'payment': 'Cash',
        'date': today(),
        'ts': 1,
      });
      expect(store.revenueOn(today()), 500);
      expect(store.turnoverOn(today()), 0);
      expect(store.monthRevenue(), 500);
      expect(store.monthTurnover(), 0);
    });

    test('Cash In counts in Turnover, not in Revenue', () async {
      final store = await demoStore();
      await store.addCashIn(source: 'Personal money', amount: 2000);
      expect(store.revenueOn(today()), 0);
      expect(store.turnoverOn(today()), 2000);
    });
  });

  group('Cash In delete (verified working — tests only)', () {
    test('Cash pocket: delete reverses Cash, Total, Earned fully', () async {
      final store = await demoStore();
      await store.setCashBalance(1000);
      final saleId = await store.addCashIn(
        source: 'Personal money',
        amount: 2000,
      );
      expect(store.cashBalance, 3000);
      expect(store.todayEarned(), 2000);
      await store.deleteRecord('sales', saleId);
      expect(store.cashBalance, 1000);
      expect(store.todayEarned(), 0);
      await store.moneySelfHeal();
      expect(store.cashBalance, 1000);
      expect(store.col('sales'), isEmpty);
    });

    test('online pocket: delete reverses the account, not Cash', () async {
      final store = await demoStore();
      await store.setOnlineOpening('Easypaisa', 1000);
      final saleId = await store.addCashIn(
        source: 'Bank transfer',
        amount: 2000,
        pocket: 'Easypaisa',
      );
      expect(store.onlineBalance('Easypaisa'), 3000);
      expect(store.cashBalance, 0);
      await store.deleteRecord('sales', saleId);
      expect(store.onlineBalance('Easypaisa'), 1000);
      expect(store.cashBalance, 0);
      await store.moneySelfHeal();
      expect(store.onlineBalance('Easypaisa'), 1000);
    });

    test('old entry (11 Dec): delete reverses and stays gone after '
        'reload', () async {
      final store = await demoStore();
      await store.setCashBalance(1000);
      final saleId = await store.addCashIn(
        source: 'Personal money',
        amount: 2000,
        date: '2026-12-11',
      );
      expect(store.cashBalance, 3000);
      await store.deleteRecord('sales', saleId);
      expect(store.cashBalance, 1000);
      final snap = {for (final c in kCollections) c: List.of(store.col(c))};
      store.applyRemoteSnapshot(snap);
      await store.moneySelfHeal();
      expect(store.cashBalance, 1000);
      expect(store.col('sales'), isEmpty);
      expect(store.col('moneyTxns'), isEmpty);
    });
  });

  group('Price Check lookup', () {
    Future<ShopStore> stockedStore() async {
      final store = await demoStore();
      await store.add('stock', {
        'name': 'Test Pen',
        'brand': 'Deli',
        'cat': 'Stationery',
        'desc': '',
        'buy': 100.0,
        'sell': 350.0,
        'qty': 5,
        'imei': '',
        'code': 'AES-1001',
      });
      await store.add('stock', {
        'name': 'Notebook A5',
        'brand': '',
        'cat': 'Stationery',
        'desc': '',
        'buy': 80.0,
        'sell': 150.0,
        'qty': 12,
        'imei': '',
        'code': 'AES-1002',
      });
      return store;
    }

    test('exact code finds the product with its selling price', () async {
      final store = await stockedStore();
      final row = store.findProductForPriceCheck('AES-1001');
      expect(row, isNotNull);
      expect(row!['name'], 'Test Pen');
      expect((row['sell'] as num).toDouble(), 350);
    });

    test('exact name finds the product; unknown code finds nothing', () async {
      final store = await stockedStore();
      expect(store.findProductForPriceCheck('Notebook A5')?['sell'], 150);
      expect(store.findProductForPriceCheck('AES-9999'), isNull);
      expect(store.findProductForPriceCheck('No Such Thing'), isNull);
      expect(store.findProductForPriceCheck(''), isNull);
    });

    test('empty store finds nothing instead of crashing', () async {
      final store = await demoStore();
      expect(store.findProductForPriceCheck('AES-1001'), isNull);
    });
  });
}
