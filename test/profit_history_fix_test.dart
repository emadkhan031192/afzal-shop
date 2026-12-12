import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// v1.1.0+6 — profit + old-history fixes.
///
/// BUG 1 root causes (all reproduced here, all failed before the fix):
///  1. the self-heal's standalone-sale backfill double-posted every
///     Quick/Linked print job (the job's sale record has no ledger row
///     under its own id — its money sits on the PRT- row), so each
///     print job's Rs 200 counted twice from the first open onwards;
///  2. the prune kept unlinked 'sale'/'service' rows unconditionally,
///     so a bonus/sale profit row whose record was deleted stayed in
///     Earned forever;
///  3. fuzzy same-date/same-amount matching let an orphan adopt a
///     same-day twin's record (deleted Jazz 5000 buy; deleted Rs 200
///     print) — one-to-one claiming now stops that;
///  4. the backfill re-posted money for records whose invoice was
///     deleted (orphan RCH sale) — orphan records are now pruned
///     before any backfill runs.
///
/// BUG 2 root causes (also reproduced here):
///  1. the app had NO clear-all at all, so cleared data had no
///     tombstones/clear sequence and the next snapshot re-applied it;
///  2. _loadFromFirestore REPLACED the tombstone set with the server
///     copy, so a stale server profile wiped local tombstones;
///  3. orphan records (sale/job/etxn/order whose parent invoice is
///     gone) were never pruned, so they kept rendering — and the
///     backfill re-posted their money.
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  String today() => Ui.todayKey();

  group('BUG 1 — profit with the user\'s numbers', () {
    test('orphan Rs 120 bonus + Rs 200 printing rows are pruned on '
        'open: Primary Profit 450, Profit after expenses -2550, then '
        '450/450 after the Rs 3000 expense is deleted', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setLoadOpening('Jazz', 2000);
      // Legit earned 450: Rs 250 service + Rs 200 print (Cash).
      await store.createSale({
        'type': 'service',
        'desc': 'CV Designing',
        'customer': '',
        'phone': '',
        'amount': 250.0,
        'profit': 250.0,
        'payment': 'Cash',
        'date': today(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      await store.createSale({
        'type': 'printing',
        'desc': 'B&W print L',
        'customer': '',
        'phone': '',
        'amount': 200.0,
        'profit': 200.0,
        'payment': 'Cash',
        'date': today(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      // Legit Rs 3,000 expense (record + ledger row).
      final expenseId = await store.addExpensePocket(
        desc: 'Shop rent share',
        amount: 3000,
        pocket: 'Cash',
      );
      expect(store.earnedOn(today()), 450);
      expect(store.expensesOn(today()), 3000);
      expect(store.cashBalance, 7250);
      expect(store.loadBalance('Jazz'), 2000);
      expect(store.totalMoneyNow(), 9250);

      // Stuck orphans, as on the user's phone: a Rs 120 bonus profit
      // row whose sale record is gone, and a Rs 200 printing row whose
      // job is gone (a same-day Rs 200 print exists — the old fuzzy
      // match adopted it and kept the orphan).
      await store.add('moneyTxns', {
        'kind': 'sale',
        'cat': 'sales',
        'date': today(),
        'cashDelta': 120.0,
        'loadDelta': {},
        'accountDelta': {},
        'profitDelta': 120.0,
        'amount': 120.0,
        'ref': 'SL-deleted-sale',
        'recordId': 'deleted-sale',
        'desc': 'stuck load bonus 120',
      });
      await store.add('moneyTxns', {
        'kind': 'print',
        'cat': 'printing',
        'date': today(),
        'cashDelta': 200.0,
        'loadDelta': {},
        'accountDelta': {},
        'profitDelta': 200.0,
        'amount': 200.0,
        'ref': 'PRT-deleted-job',
        'recordId': 'deleted-job',
        'desc': 'stuck printing 200',
      });
      // Before the self-heal the stuck money is in the figures.
      expect(store.earnedOn(today()), 770);
      expect(store.profitOn(today()), -2230);

      final res = await store.moneySelfHeal();
      expect(res['pruned'], 2);
      expect(store.earnedOn(today()), 450);
      expect(store.profitOn(today()), -2550);
      expect(store.expensesOn(today()), 3000);
      expect(store.cashBalance, 7250);
      expect(store.loadBalance('Jazz'), 2000);
      expect(store.totalMoneyNow(), 9250);

      // Delete the Rs 3,000 expense: Spent 0, both profits 450.
      await store.deleteRecord('expenses', expenseId);
      expect(store.expensesOn(today()), 0);
      expect(store.earnedOn(today()), 450);
      expect(store.profitOn(today()), 450);
      expect(store.cashBalance, 10250);
      expect(store.totalMoneyNow(), 12250);
      // And a second heal changes nothing (no resurrection).
      await store.moneySelfHeal();
      expect(store.earnedOn(today()), 450);
      expect(store.profitOn(today()), 450);
    });

    test('unlinked load_buy orphan cannot hide behind a legit twin '
        'buy (same company/date/amount)', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setLoadOpening('Jazz', 2000);
      await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
      expect(store.earnedOn(today()), 120);
      expect(store.loadBalance('Jazz'), 7120);
      await store.add('moneyTxns', {
        'kind': 'load_buy',
        'cat': 'load',
        'date': today(),
        'cashDelta': -5000.0,
        'loadDelta': {'Jazz': 5120.0},
        'accountDelta': {},
        'profitDelta': 120.0,
        'amount': 5000.0,
        'company': 'Jazz',
        'ref': '',
        'recordId': '',
        'desc': 'duplicate orphan buy',
      });
      expect(store.earnedOn(today()), 240);
      final res = await store.moneySelfHeal();
      expect(res['pruned'], 1);
      expect(store.earnedOn(today()), 120);
      expect(store.loadBalance('Jazz'), 7120);
      expect(store.cashBalance, 4800);
    });

    test('service orphan naming a deleted invoice is pruned', () async {
      final store = await demoStore();
      await store.setCashOpening(1000);
      await store.add('moneyTxns', {
        'kind': 'service',
        'cat': 'services',
        'date': today(),
        'cashDelta': 200.0,
        'loadDelta': {},
        'accountDelta': {},
        'profitDelta': 200.0,
        'amount': 200.0,
        'ref': 'INV-2026-12-12-999',
        'recordId': '',
        'invoiceNo': 'INV-2026-12-12-999',
        'desc': 'orphan service 200',
      });
      final res = await store.moneySelfHeal();
      expect(res['pruned'], 1);
      expect(store.todayEarned(), 0);
    });

    test('quickPrint/linkedPrint money is posted once, survives a '
        'heal, and leaves nothing behind when the job is deleted', () async {
      final store = await demoStore();
      await store.setCashOpening(1000);
      await store.quickPrint(
        type: 'B/W A4',
        pages: 10,
        amount: 200,
        source: 'Quick Sale',
      );
      expect(store.todayEarned(), 200);
      expect(store.col('moneyTxns').length, 1);
      var res = await store.moneySelfHeal();
      expect(res['backfilled'], 0);
      expect(store.todayEarned(), 200);
      expect(store.col('moneyTxns').length, 1);
      await store.linkedPrint(
        type: 'Colour A4',
        pages: 5,
        amount: 150,
        source: 'Quick Sale',
        customer: 'Test',
        phone: '03000000000',
      );
      res = await store.moneySelfHeal();
      expect(res['backfilled'], 0);
      expect(store.todayEarned(), 350);
      final jobId = store.col('printing').first['id'] as String;
      await store.deleteRecord('printing', jobId);
      expect(store.todayEarned(), 150);
      await store.moneySelfHeal();
      expect(store.todayEarned(), 150);
      expect(store.col('moneyTxns').length, 1);
    });

    test('backfill does not resurrect money from an RCH sale whose '
        'invoice is deleted — and the orphan record itself is gone', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setLoadOpening('Jazz', 2000);
      await store.add('sales', {
        'id': 'RCH-orphan-1',
        'type': 'recharge',
        'desc': 'Jazz Rs 1000',
        'customer': '',
        'phone': '',
        'amount': 1000.0,
        'profit': 10.0,
        'network': 'Jazz',
        'payment': 'Cash',
        'invoiceNo': 'INV-2026-12-12-999',
        'date': today(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      final res = await store.moneySelfHeal();
      expect(res['backfilled'], 0);
      expect(
        store.col('sales').where((s) => s['id'] == 'RCH-orphan-1'),
        isEmpty,
      );
      expect(store.todayEarned(), 0);
      expect(store.loadBalance('Jazz'), 2000);
    });
  });

  group('BUG 2 — deleted / cleared history stays gone', () {
    test('deleted sale, expense and print job stay deleted when a '
        'snapshot re-applies their server docs', () async {
      final store = await demoStore();
      await store.setCashOpening(5000);
      final saleId = await store.createSale({
        'type': 'service',
        'desc': 'CV Designing',
        'customer': '',
        'phone': '',
        'amount': 300.0,
        'profit': 300.0,
        'payment': 'Cash',
        'date': today(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      final expenseId = await store.addExpensePocket(
        desc: 'Tea',
        amount: 100,
        pocket: 'Cash',
      );
      await store.quickPrint(
        type: 'B/W A4',
        pages: 10,
        amount: 200,
        source: 'Quick Sale',
      );
      final printJobId = store.col('printing').first['id'] as String;
      final saleDoc = Map<String, dynamic>.from(
        store.col('sales').firstWhere((s) => s['id'] == saleId),
      );
      final expenseDoc = Map<String, dynamic>.from(
        store.col('expenses').firstWhere((e) => e['id'] == expenseId),
      );
      final jobDoc = Map<String, dynamic>.from(
        store.col('printing').firstWhere((j) => j['id'] == printJobId),
      );
      await store.deleteRecord('sales', saleId!);
      await store.deleteRecord('expenses', expenseId);
      await store.deleteRecord('printing', printJobId);
      expect(store.col('sales'), isEmpty);
      expect(store.col('expenses'), isEmpty);
      expect(store.col('printing'), isEmpty);
      expect(store.todayEarned(), 0);
      expect(store.todayExpenses(), 0);

      // Simulated Firestore snapshot re-apply: the server still holds
      // the pre-delete docs (e.g. deleted on another device / on web,
      // where tombstones never synced).
      store.applyRemoteSnapshot({
        'sales': [saleDoc],
        'expenses': [expenseDoc],
        'printing': [jobDoc],
      });
      expect(store.col('sales'), isEmpty);
      expect(store.col('expenses'), isEmpty);
      expect(store.col('printing'), isEmpty);
      expect(store.todayEarned(), 0);
      expect(store.todayExpenses(), 0);

      // A re-add of a tombstoned id through the normal path is refused.
      await store.add('sales', saleDoc);
      expect(store.col('sales'), isEmpty);

      // …but a genuinely new doc still comes through a snapshot.
      store.applyRemoteSnapshot({
        'sales': [
          {
            'id': 'live-sale-1',
            'type': 'service',
            'desc': 'New work',
            'customer': '',
            'phone': '',
            'amount': 50.0,
            'profit': 50.0,
            'payment': 'Cash',
            'date': today(),
            'ts': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      });
      expect(store.col('sales').length, 1);
    });

    test('clear-all wipes everything and a pre-clear snapshot brings '
        'nothing back', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setLoadOpening('Jazz', 2000);
      await store.createSale({
        'type': 'service',
        'desc': 'CV Designing',
        'customer': '',
        'phone': '',
        'amount': 450.0,
        'profit': 450.0,
        'payment': 'Cash',
        'date': today(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      await store.addExpensePocket(desc: 'Tea', amount: 100, pocket: 'Cash');
      await store.quickPrint(
        type: 'B/W A4',
        pages: 10,
        amount: 200,
        source: 'Quick Sale',
      );
      await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
      expect(store.todayEarned(), 770);
      final preClear = <String, List<Map<String, dynamic>>>{
        for (final c in kCollections)
          c: store.col(c).map((r) => Map<String, dynamic>.from(r)).toList(),
      };
      final seqBefore = store.clearSeq;

      await store.clearAllShopData();
      expect(store.clearSeq, seqBefore + 1);
      for (final c in kCollections) {
        if (c == 'onlineAccounts') continue; // re-created empty
        expect(store.col(c), isEmpty, reason: c);
      }
      expect(store.col('onlineAccounts').length, 4);
      expect(store.cashBalance, 0);
      expect(store.loadTotal(), 0);
      expect(store.onlineTotal(), 0);
      expect(store.totalMoneyNow(), 0);
      expect(store.todayEarned(), 0);
      expect(store.todayExpenses(), 0);

      // Simulated stale snapshot: all pre-clear docs, old clear seq.
      store.applyRemoteSnapshot(preClear, remoteClearSeq: seqBefore);
      for (final c in kCollections) {
        if (c == 'onlineAccounts') continue;
        expect(store.col(c), isEmpty, reason: c);
      }
      expect(store.totalMoneyNow(), 0);
      expect(store.todayEarned(), 0);
      // A heal after the re-apply still finds nothing to resurrect.
      final res = await store.moneySelfHeal();
      expect(res['backfilled'], 0);
      expect(store.totalMoneyNow(), 0);
    });

    test('a snapshot newer than the clear is still honoured', () async {
      final store = await demoStore();
      await store.clearAllShopData();
      final seq = store.clearSeq;
      store.applyRemoteSnapshot({
        'sales': [
          {
            'id': 'post-clear-sale',
            'type': 'service',
            'desc': 'After clear',
            'customer': '',
            'phone': '',
            'amount': 100.0,
            'profit': 100.0,
            'payment': 'Cash',
            'date': today(),
            'ts': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      }, remoteClearSeq: seq);
      expect(store.col('sales').length, 1);
    });
  });
}
