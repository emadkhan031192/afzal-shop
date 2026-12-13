import 'package:afzal_shop_app/core/money.dart';
import 'package:afzal_shop_app/core/printing_rates.dart';
import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ShopStore> demoStore() async {
  final store = ShopStore(demo: true);
  await store.init();
  return store;
}

void main() {
  group('Load — Buy', () {
    test('Buy Load 5000 -> 5120: bonus 120, rate 1024 per 1000', () {
      final r = buyLoadMath(invested: 5000, worth: 5120);
      expect(r.bonus, 120);
      expect(r.ratePer1000, 1024);
    });

    test('Buy Load effects (store): Cash -Invested, load +Worth', () async {
      final store = await demoStore();
      // Fix 5 (v16.1e): Buy Load refuses Cash below zero — seed cash
      // first, as the shop would have it.
      await store.setCashOpening(9800);
      final bonus = await store.buyLoad(
        company: 'Zong',
        invested: 5000,
        worth: 5120,
      );
      expect(bonus, 120);
      expect(store.cashBalance, 9800 - 5000);
      expect(store.loadBalance('Zong'), 5120);
      expect(store.loadBalance('Jazz'), 0);
    });
  });

  group('Load — Sell (end of day, one entry)', () {
    test('10x Zong 250 pack: Given 2500 = Deducted 2300 + Commission 200', () {
      expect(
        validateSellLoad(
          given: 2500,
          deducted: 2300,
          commission: 200,
          cashReceived: 2500,
        ),
        isNull,
      );
      final fx = sellLoadEffects(
        deducted: 2300,
        cashReceived: 2500,
        commission: 200,
      );
      expect(fx.loadDelta, -2300); // load goes down by DEDUCTED, not Given
      expect(fx.cashDelta, 2500);
      expect(fx.profitDelta, 200);
    });

    test('normal load: Given = Deducted, Commission 0', () {
      expect(
        validateSellLoad(
          given: 1000,
          deducted: 1000,
          commission: 0,
          cashReceived: 1000,
        ),
        isNull,
      );
    });

    test('mismatch: validation warns and store refuses to save', () async {
      final error = validateSellLoad(
        given: 2500,
        deducted: 2300,
        commission: 150, // wrong: 2500-2300 = 200, not 150
        cashReceived: 2500,
      );
      expect(error, isNotNull);
      expect(error, contains('Does not add up'));
      expect(error, contains('Nothing was saved'));

      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.buyLoad(company: 'Zong', invested: 5000, worth: 5120);
      final err = await store.sellLoadDay(
        given: 2500,
        deducted: 2300,
        commission: 150,
        cashReceived: 2500,
        deductedByCompany: {'Zong': 2300},
      );
      expect(err, isNotNull);
      // Nothing moved: balances unchanged, no sale recorded.
      expect(store.loadBalance('Zong'), 5120);
      expect(store.cashBalance, 9800 - 5000);
      expect(store.col('sales').where((s) => s['type'] == 'load'), isEmpty);
      expect(store.col('loadTxns').where((t) => t['kind'] == 'sell'), isEmpty);
    });

    test('cash received must equal given', () {
      expect(
        validateSellLoad(
          given: 2500,
          deducted: 2300,
          commission: 200,
          cashReceived: 2400,
        ),
        contains('Cash Received'),
      );
    });

    test('valid end-of-day sale (store): load -Deducted, Cash +Cash, Profit +Commission', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.buyLoad(company: 'Zong', invested: 5000, worth: 5120);
      final err = await store.sellLoadDay(
        given: 2500,
        deducted: 2300,
        commission: 200,
        cashReceived: 2500,
        deductedByCompany: {'Zong': 2300},
      );
      expect(err, isNull);
      expect(store.loadBalance('Zong'), 5120 - 2300);
      expect(store.cashBalance, 9800 - 5000 + 2500);
      // Earned = buy bonus 120 + sell commission 200 (one ledger).
      expect(store.todayEarned(), 320);
    });
  });

  group('Load — Sell, two-input form (Phase 4.1)', () {
    test('Sold 2500 / Commission 200 from 5120: Deducted 2300, 2820 left', () {
      final m = sellLoadSimpleMath(
        sold: 2500,
        commission: 200,
        loadBalance: 5120,
      );
      expect(m.deducted, 2300);
      expect(m.remainingLoad, 2820);
      expect(m.cashDelta, 2500);
      expect(m.profitDelta, 200);
    });

    test('Commission equal to Sold is allowed (Deducted 0)', () {
      expect(validateSellLoadSimple(sold: 250, commission: 250), isNull);
      expect(
        sellLoadSimpleMath(
          sold: 250,
          commission: 250,
          loadBalance: 5120,
        ).deducted,
        0,
      );
    });

    test('Commission more than Sold is refused, one plain line', () {
      expect(
        validateSellLoadSimple(sold: 2500, commission: 2600),
        'Commission cannot be more than Load Sold',
      );
      expect(validateSellLoadSimple(sold: 2500, commission: 200), isNull);
    });

    test('sellLoadSimple (store): load -2300, Cash +2500, Profit +200, '
        'history keeps given/deducted/cash', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.buyLoad(company: 'Zong', invested: 5000, worth: 5120);
      final err = await store.sellLoadSimple(
        company: 'Zong',
        sold: 2500,
        commission: 200,
      );
      expect(err, isNull);
      expect(store.loadBalance('Zong'), 2820); // 5120 - 2300
      expect(store.cashBalance, 9800 - 5000 + 2500);
      // Earned = buy bonus 120 + sell commission 200 (one ledger).
      expect(store.todayEarned(), 320);
      final txn = store.col('loadTxns').firstWhere((t) => t['kind'] == 'sell');
      expect(txn['given'], 2500);
      expect(txn['deducted'], 2300);
      expect(txn['commission'], 200);
      expect(txn['cashReceived'], 2500);
      final summary = store.loadDaySummary(Ui.todayKey());
      expect(summary['given'], 2500);
      expect(summary['deducted'], 2300);
      expect(summary['commission'], 200);
      expect(summary['cashCollected'], 2500);
    });

    test(
      'sellLoadSimple refuses Commission > Sold and saves nothing',
      () async {
        final store = await demoStore();
        await store.setCashOpening(9800);
        await store.buyLoad(company: 'Zong', invested: 5000, worth: 5120);
        final err = await store.sellLoadSimple(
          company: 'Zong',
          sold: 2500,
          commission: 2600,
        );
        expect(err, 'Commission cannot be more than Load Sold');
        expect(store.loadBalance('Zong'), 5120);
        expect(store.cashBalance, 9800 - 5000);
        expect(store.col('sales').where((s) => s['type'] == 'load'), isEmpty);
        expect(
          store.col('loadTxns').where((t) => t['kind'] == 'sell'),
          isEmpty,
        );
      },
    );
  });

  group('By-date filters (Phase 4.1)', () {
    test('date helpers: key round-trip + display format', () {
      expect(Ui.dateKeyOf(DateTime(2026, 12, 10)), '2026-12-10');
      expect(Ui.displayDate('2026-12-10'), '10 Dec 2026');
      expect(Ui.displayDate('2026-01-05'), '5 Jan 2026');
      expect(Ui.isTodayKey(Ui.todayKey()), isTrue);
      expect(
        Ui.isTodayKey('2026-12-10') == (Ui.todayKey() == '2026-12-10'),
        isTrue,
      );
    });

    test(
      'rowsOn / revenueOn / earnedOn / profitOn return only that date',
      () async {
        final store = await demoStore();
        await store.add('sales', {
          'type': 'product',
          'desc': 'USB Cable',
          'amount': 1000.0,
          'profit': 200.0,
          'date': '2026-12-10',
          'payment': 'Cash',
        });
        await store.add('sales', {
          'type': 'product',
          'desc': 'Mouse',
          'amount': 500.0,
          'profit': 100.0,
          'date': '2026-12-09',
          'payment': 'Cash',
        });
        await store.add('expenses', {
          'desc': 'Tea',
          'amount': 50.0,
          'date': '2026-12-10',
        });
        // Raw records get their ledger rows from the self-heal backfill.
        await store.moneySelfHeal();
        expect(store.rowsOn('sales', '2026-12-10').length, 1);
        expect(store.rowsOn('sales', '2026-12-10').first['desc'], 'USB Cable');
        expect(store.rowsOn('sales', '2026-12-08'), isEmpty);
        expect(store.revenueOn('2026-12-10'), 1000);
        expect(store.revenueOn('2026-12-09'), 500);
        expect(store.earnedOn('2026-12-10'), 200);
        expect(store.profitOn('2026-12-10'), 150); // 200 earned - 50 expense
        expect(store.profitOn('2026-12-09'), 100);
        // Today has none of these rows — never mislabelled as today.
        if (Ui.todayKey() != '2026-12-10' && Ui.todayKey() != '2026-12-09') {
          expect(store.revenueOn(Ui.todayKey()), 0);
        }
      },
    );
  });

  group('Online accounts', () {
    test('Send Rs 1000 Easypaisa: only Easypaisa -1000, Cash +1010', () async {
      final store = await demoStore();
      // Fix 5 (v16.1e): the deposit's cash leg refuses Cash below
      // zero — seed cash first, as the shop would have it.
      await store.setCashOpening(9800);
      await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'deposit',
        amount: 5000,
      );
      expect(store.onlineBalance('Easypaisa'), 5000);
      final fee = await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'send',
        amount: 1000,
      );
      expect(fee, 10); // Rs 10 / 1000
      expect(store.onlineBalance('Easypaisa'), 4000);
      expect(store.onlineBalance('JazzCash'), 0);
      expect(store.onlineBalance('UBL'), 0);
      expect(store.onlineBalance('Bank of Khyber'), 0);
      expect(store.cashBalance, 9800 - 5000 + 1010);
    });

    test('Withdraw direction: account +Amount, Cash -(Amount-Fee)', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.recordOnlineTxn(
        account: 'JazzCash',
        kind: 'deposit',
        amount: 5000,
      );
      final fee = await store.recordOnlineTxn(
        account: 'JazzCash',
        kind: 'withdraw',
        amount: 1000,
      );
      expect(fee, 20); // Rs 20 / 1000 withdraw
      expect(store.onlineBalance('JazzCash'), 6000);
      // Shop hands the customer 1000 - 20 fee = 980 cash (keeps the fee).
      expect(store.cashBalance, 9800 - 5000 - 980);
      expect(store.onlineBalance('Easypaisa'), 0);
    });

    test('UBL / Bank of Khyber use the same default fees', () {
      expect(onlineFeeFor(1000, 10), 10);
      expect(onlineFeeFor(1000, 20), 20);
      final send = onlineTxnEffects(kind: 'send', amount: 1000, fee: 10);
      expect(send.accountDelta, -1000);
      expect(send.cashDelta, 1010);
      expect(send.profitDelta, 10);
    });

    test('Deposit: account up, cash down, no fee, no profit', () {
      final fx = onlineTxnEffects(kind: 'deposit', amount: 2000, fee: 0);
      expect(fx.accountDelta, 2000);
      expect(fx.cashDelta, -2000);
      expect(fx.profitDelta, 0);
    });
  });

  group('Invoices', () {
    test('invoice number format + sequence', () {
      expect(invoiceNumber('2026-12-11', 1), 'INV-2026-12-11-001');
      expect(nextInvoiceSeq(['INV-2026-12-11-001'], '2026-12-11'), 2);
      expect(nextInvoiceSeq([], '2026-12-11'), 1);
    });

    test('Total - Paid = Due', () {
      final lines = [
        const InvoiceLine(kind: 'product', name: 'USB Cable', price: 1000),
        const InvoiceLine(
          kind: 'printing',
          name: 'B/W A4 × 8 pages',
          price: 130,
        ),
      ];
      final t = invoiceTotals(lines, 565);
      expect(t.total, 1130);
      expect(t.due, 565);
      expect(invoiceTotals(lines, 1130).due, 0);
    });

    test('mixed invoice (store): stock + B&W 8 pages flat = Rs 160, paid half -> Due', () async {
      final store = await demoStore();
      final productId = await store.add('stock', {
        'name': 'USB Cable',
        'code': 'AES-1001',
        'category': 'Mobile Accessories',
        'buy': 800.0,
        'sell': 1000.0,
        'qty': 5,
      });
      // B&W 8 pages, flat: 8x20 = Rs 160.
      final printPrice = computePrintPrice(kind: PrintKind.bw, pages: 8);
      expect(printPrice.total, 160);
      expect(printPrice.lines, ['8 × Rs 20 = Rs 160']);
      final number = await store.createInvoice(
        lines: [
          InvoiceLine(
            kind: 'product',
            name: 'USB Cable',
            price: 1000,
            productId: productId,
          ),
          const InvoiceLine(
            kind: 'printing',
            name: 'B/W A4 × 8 pages',
            price: 160,
          ),
        ],
        paidNow: 580, // half of 1160
        pocket: 'Cash',
        customer: 'Ahmed',
        phone: '03161185662',
      );
      expect(number, startsWith('INV-'));
      expect(store.col('stock').first['qty'], 4); // stock down by 1
      expect(store.cashBalance, 580); // Cash up by Paid only
      final customer = store
          .col('customers')
          .firstWhere((c) => c['name'] == 'Ahmed');
      expect(customer['balance'], 580); // Balance Due = Total - Paid
      expect(customer['totalSpent'], 1160);
      final invoice = store
          .col('invoices')
          .firstWhere((i) => i['number'] == number);
      expect(invoice['total'], 1160);
      expect(invoice['due'], 580);
      // Service / linked-print lines create Pending to-dos; the printing
      // line on this invoice created one.
      expect(
        store.col('todos').where((t) => (t['done'] as bool?) != true),
        isNotEmpty,
      );
      // The printing line also created a Printing history record.
      expect(store.col('printing').length, 1);
      expect(store.col('printing').first['total'], 160);
    });

    test('paid more than total is refused', () async {
      final store = await demoStore();
      expect(
        () => store.createInvoice(
          lines: [
            const InvoiceLine(kind: 'service', name: 'CV Design', price: 500),
          ],
          paidNow: 600,
          pocket: 'Cash',
        ),
        throwsArgumentError,
      );
      expect(store.col('invoices'), isEmpty);
    });
  });

  group('Printing — small vs linked', () {
    test('day split separates quick (no customer) from linked jobs', () {
      final split = printingDaySplit([
        {'amount': 130.0, 'customer': ''},
        {'amount': 50.0, 'customer': ''},
        {'amount': 500.0, 'customer': 'Ahmed'},
      ]);
      expect(split.smallTotal, 180);
      expect(split.linkedTotal, 500);
      expect(split.smallCount, 2);
      expect(split.linkedCount, 1);
    });

    test('print ready WhatsApp message', () {
      expect(
        printReadyMessage(amount: 250),
        'Assalam o Alaikum, your print is ready. '
        'Afzal E Services, Rs 250',
      );
    });

    test('other print types fall back to the flat B&W rate when unset', () {
      expect(otherPrintRate(type: 'Photocopy', storedRates: {}), 20);
      expect(
        otherPrintRate(type: 'Photocopy', storedRates: {'Photocopy': 5.0}),
        5,
      );
    });
  });

  group('Dashboard + Cash Close', () {
    test('Total Money = Cash + Load + Online', () {
      expect(totalMoney(cash: 1000, loadTotal: 2000, onlineTotal: 3000), 6000);
    });

    test("Today's Profit = Earned - Expenses", () {
      expect(profitToday(earnedToday: 5000, expensesToday: 1200), 3800);
    });

    test('Cash Close Total = Cash + Load + Online (pure)', () {
      final close = cashClose(
        cashStarted: 2000,
        closingCash: 3500,
        loadTotal: 2820,
        onlineTotal: 4000,
        earnedToday: 2500,
        expensesToday: 1000,
      );
      expect(close.total, 3500 + 2820 + 4000);
      expect(close.profit, 1500);
      expect(close.closingCash, 3500);
    });

    test('closeDay (store): saves once, never overwrites balances, closing '
        'cash becomes tomorrow\'s opening', () async {
      final store = await demoStore();
      // Fix 5 (v16.1e): Buy Load + the deposit refuse Cash below zero.
      // Seed with Cash In (a today ledger row) so today's opening
      // stays 0 while the shop has cash to move.
      await store.addCashIn(source: 'Opening', amount: 9800);
      await store.buyLoad(company: 'Zong', invested: 5000, worth: 5120);
      await store.sellLoadDay(
        given: 2500,
        deducted: 2300,
        commission: 200,
        cashReceived: 2500,
        deductedByCompany: {'Zong': 2300},
      );
      await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'deposit',
        amount: 5000,
      );
      await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'send',
        amount: 1000,
      );
      final cashBefore = store.cashBalance;
      final loadBefore = store.loadTotal();
      final onlineBefore = store.onlineTotal();
      final record = await store.closeDay();
      expect(record, isNotNull);
      final total = (record!['totalMoney'] as num).toDouble();
      expect(
        total,
        store.cashBalance + store.loadTotal() + store.onlineTotal(),
      );
      // Closing never overwrites balances.
      expect(store.cashBalance, cashBefore);
      expect(store.loadTotal(), loadBefore);
      expect(store.onlineTotal(), onlineBefore);
      // Opening is derived from the ledger: nothing before today.
      expect(record['opening'], 0);
      expect(await store.closeDay(), isNull); // already closed: no double close
      // Tomorrow's derived opening IS the closing cash.
      final tomorrow = Ui.dateKeyOf(
        DateTime.now().add(const Duration(days: 1)),
      );
      expect(
        (store.dayOpening(tomorrow)['cash'] as num).toDouble(),
        store.cashBalance,
      );
    });

    test('Pay Udhar: Cash up, Balance Due down', () async {
      final store = await demoStore();
      final id = await store.saveCustomer(
        name: 'Ahmed',
        phone: '03161185662',
        balanceDelta: 565,
        spentDelta: 1130,
      );
      final remaining = await store.payUdhar(id, 265);
      expect(remaining, 300);
      expect(store.cashBalance, 265);
    });
  });

  group('Reports — best / slowest category', () {
    test('best and slowest from earned map', () {
      final r = bestSlowestCategory({
        'Sales': 5000,
        'Printing': 800,
        'Services': 0,
        'Load': 200,
        'Online': 50,
      });
      expect(r.best, 'Sales');
      expect(r.slowest, 'Online');
      expect(bestSlowestCategory({}).best, '—');
    });
  });
}
