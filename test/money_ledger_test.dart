import 'package:afzal_shop_app/core/money.dart';
import 'package:afzal_shop_app/core/printing_rates.dart';
import 'package:afzal_shop_app/core/theme.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Single-ledger money engine (v1.1.0): every rupee moves through one
/// ledger row, balances recompute from base + ledger, deletes reverse by
/// linked record id, and the self-heal prunes orphans + backfills gaps.
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  group("User's exact load case", () {
    test('9800/2000 -> buy 5000/5120 -> 4800/7120/11920/earning+120 '
        '-> delete -> 9800/2000/11800/earning 0', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setLoadOpening('Jazz', 2000);
      expect(store.cashBalance, 9800);
      expect(store.loadBalance('Jazz'), 2000);
      expect(store.totalMoneyNow(), 11800);
      expect(store.todayEarned(), 0);

      final bonus = await store.buyLoad(
        company: 'Jazz',
        invested: 5000,
        worth: 5120,
      );
      expect(bonus, 120);
      expect(store.cashBalance, 4800);
      expect(store.loadBalance('Jazz'), 7120);
      expect(store.totalMoneyNow(), 11920);
      expect(store.todayEarned(), 120);

      final buyId =
          store.col('loadTxns').firstWhere((t) => t['kind'] == 'buy')['id']
              as String;
      expect(
        store.describeDelete('loadTxns', buyId),
        contains('Cash + Rs 5,000'),
      );
      await store.deleteRecord('loadTxns', buyId);
      expect(store.cashBalance, 9800);
      expect(store.loadBalance('Jazz'), 2000);
      expect(store.totalMoneyNow(), 11800);
      expect(store.todayEarned(), 0);
      expect(store.col('moneyTxns'), isEmpty);
    });

    test('setCashOpening twice does not double-post (A15)', () async {
      final store = await demoStore();
      await store.setCashOpening(700);
      expect(store.cashBalance, 700);
      await store.setCashOpening(700);
      expect(store.cashBalance, 700);
      expect(store.col('moneyTxns'), isEmpty);
      await store.setCashOpening(0);
      expect(store.cashBalance, 0);
    });
  });

  group('Self-heal', () {
    test('orphan printing row is pruned', () async {
      final store = await demoStore();
      await store.setCashOpening(1000);
      await store.add('moneyTxns', {
        'kind': 'print',
        'cat': 'printing',
        'date': Ui.todayKey(),
        'cashDelta': 200.0,
        'loadDelta': {},
        'accountDelta': {},
        'profitDelta': 200.0,
        'amount': 200.0,
        'ref': 'PRT-no-such-job',
        'recordId': 'no-such-job',
        'desc': 'orphan print',
      });
      expect(store.cashBalance, 1200);
      expect(store.todayEarned(), 200);
      final res = await store.moneySelfHeal();
      expect(res['pruned'], 1);
      expect(store.cashBalance, 1000);
      expect(store.todayEarned(), 0);
      expect(store.col('moneyTxns'), isEmpty);
    });

    test('orphan load-buy row (the stuck Rs 120) is pruned', () async {
      final store = await demoStore();
      await store.add('moneyTxns', {
        'kind': 'load_buy',
        'cat': 'load',
        'date': Ui.todayKey(),
        'cashDelta': -5000.0,
        'loadDelta': {'Jazz': 5120.0},
        'accountDelta': {},
        'profitDelta': 120.0,
        'amount': 5000.0,
        'company': 'Jazz',
        'ref': 'PKG-no-such-pkg',
        'recordId': 'no-such-pkg',
        'desc': 'stuck buy',
      });
      expect(store.loadBalance('Jazz'), 5120);
      expect(store.todayEarned(), 120);
      final res = await store.moneySelfHeal();
      expect(res['pruned'], 1);
      expect(store.loadBalance('Jazz'), 0);
      expect(store.cashBalance, 0);
      expect(store.todayEarned(), 0);
    });

    test(
      'legacy Settings-opening row is dropped, base is not double-counted',
      () async {
        final store = await demoStore();
        await store.setCashOpening(500);
        await store.add('moneyTxns', {
          'kind': 'opening',
          'cat': 'sales',
          'date': Ui.todayKey(),
          'cashDelta': 500.0,
          'loadDelta': {},
          'accountDelta': {},
          'profitDelta': 0.0,
          'amount': 500.0,
          'desc': 'Opening changed in Settings',
        });
        final res = await store.moneySelfHeal();
        expect(res['droppedLegacyOpening'], 1);
        expect(store.cashBalance, 500);
      },
    );

    test('missing row is backfilled for a raw expense record', () async {
      final store = await demoStore();
      await store.setCashOpening(1000);
      await store.add('expenses', {
        'desc': 'Tea',
        'amount': 50.0,
        'pocket': 'Cash',
        'date': Ui.todayKey(),
      });
      final res = await store.moneySelfHeal();
      expect(res['backfilled'], greaterThanOrEqualTo(1));
      expect(store.cashBalance, 950);
      expect(store.todayExpenses(), 50);
    });
  });

  group('Online balances — Set + Reject', () {
    test(
      'setOnlineBalance replaces (not adds) and posts no ledger row',
      () async {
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
        final rowsBefore = store.col('moneyTxns').length;
        await store.setOnlineBalance('Easypaisa', 2000);
        expect(store.onlineBalance('Easypaisa'), 2000);
        expect(store.col('moneyTxns').length, rowsBefore);
        expect(store.todayEarned(), 0);
        await store.setOnlineBalance('Easypaisa', 3000);
        expect(store.onlineBalance('Easypaisa'), 3000);
        expect(store.col('moneyTxns').length, rowsBefore);
      },
    );

    test('Send 2500 from Easypaisa 2000 throws the exact message and '
        'moves nothing', () async {
      final store = await demoStore();
      await store.setOnlineBalance('Easypaisa', 2000);
      const expected =
          'Not enough in Easypaisa — you have Rs 2000, '
          'you tried to send Rs 2500.';
      expect(
        () => store.recordOnlineTxn(
          account: 'Easypaisa',
          kind: 'send',
          amount: 2500,
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', expected),
        ),
      );
      expect(store.onlineBalance('Easypaisa'), 2000);
      expect(store.cashBalance, 0);
      expect(store.col('etxns'), isEmpty);
      expect(store.col('moneyTxns'), isEmpty);
    });

    test('Send 1500 from Easypaisa 2000 -> Easypaisa 500, Cash +1515 '
        '(fee Rs 15 at Rs 10/1000)', () async {
      final store = await demoStore();
      await store.setOnlineBalance('Easypaisa', 2000);
      final fee = await store.recordOnlineTxn(
        account: 'Easypaisa',
        kind: 'send',
        amount: 1500,
      );
      expect(fee, 15);
      expect(store.onlineBalance('Easypaisa'), 500);
      expect(store.cashBalance, 1515);
      expect(store.todayEarned(), 15);
    });

    test(
      'expense from an online pocket that cannot cover it is refused',
      () async {
        final store = await demoStore();
        await store.setOnlineBalance('JazzCash', 100);
        expect(
          () => store.addExpensePocket(
            desc: 'Too big',
            amount: 500,
            pocket: 'JazzCash',
          ),
          throwsA(isA<StateError>()),
        );
        expect(store.onlineBalance('JazzCash'), 100);
        expect(store.col('expenses'), isEmpty);
      },
    );

    test('invoice with an online Send line the account cannot cover '
        'refuses the whole invoice', () async {
      final store = await demoStore();
      await store.setOnlineBalance('Easypaisa', 5000);
      expect(
        () => store.createInvoice(
          lines: [
            const InvoiceLine(
              kind: 'online',
              name: 'Easypaisa Send',
              price: 60,
              txnAmount: 6000,
              provider: 'Easypaisa',
            ),
          ],
          paidNow: 60,
          pocket: 'Cash',
        ),
        throwsA(isA<StateError>()),
      );
      expect(store.col('invoices'), isEmpty);
      expect(store.col('moneyTxns'), isEmpty);
      expect(store.onlineBalance('Easypaisa'), 5000);
    });
  });

  group('Invoice online + recharge lines post money', () {
    test(
      'online Send line posts the full transfer leg + paid fee share',
      () async {
        final store = await demoStore();
        await store.setOnlineBalance('Easypaisa', 5000);
        final number = await store.createInvoice(
          lines: [
            const InvoiceLine(
              kind: 'online',
              name: 'Easypaisa Send',
              price: 10,
              txnAmount: 1000,
              provider: 'Easypaisa',
            ),
          ],
          paidNow: 10,
          pocket: 'Cash',
        );
        expect(number, startsWith('INV-'));
        expect(store.onlineBalance('Easypaisa'), 4000);
        expect(store.cashBalance, 1010); // 1000 transferred + 10 fee
        expect(store.todayEarned(), 10);
        // etxn record stores the fee under BOTH 'comm' and 'commission'.
        final etxn = store.col('etxns').single;
        expect(etxn['comm'], 10);
        expect(etxn['commission'], 10);
      },
    );

    test(
      'recharge line posts load_sell: Load down, Cash up by paid share',
      () async {
        final store = await demoStore();
        await store.setCashOpening(9800);
        await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
        final number = await store.createInvoice(
          lines: [
            const InvoiceLine(
              kind: 'recharge',
              name: 'Jazz Recharge',
              price: 1000,
              provider: 'Jazz',
            ),
          ],
          paidNow: 1000,
          pocket: 'Cash',
        );
        expect(number, startsWith('INV-'));
        // Commission 10 (Rs 10/1000): Load down by 990, Cash up by 1000.
        expect(store.loadBalance('Jazz'), 5120 - 990);
        expect(store.cashBalance, 9800 - 5000 + 1000);
        expect(store.todayEarned(), 120 + 10);
      },
    );

    test(
      'recharge line half-paid: Cash up by paid share only, rest Udhar',
      () async {
        final store = await demoStore();
        await store.setCashOpening(9800);
        await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
        await store.createInvoice(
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
          customer: 'Ahmed',
          phone: '03161185662',
        );
        expect(store.loadBalance('Jazz'), 5120 - 990);
        expect(store.cashBalance, 9800 - 5000 + 400);
        final customer = store
            .col('customers')
            .firstWhere((c) => c['name'] == 'Ahmed');
        expect(customer['balance'], 600); // due = 1000 - 400
      },
    );
  });

  group('Cash In', () {
    test(
      'Cash In 2000 -> Cash/Total +2000, Earned +2000, delete reverses',
      () async {
        final store = await demoStore();
        final saleId = await store.addCashIn(
          source: 'Personal money',
          amount: 2000,
        );
        expect(store.cashBalance, 2000);
        expect(store.totalMoneyNow(), 2000);
        expect(store.todayEarned(), 2000);
        expect(
          store.col('sales').firstWhere((s) => s['id'] == saleId)['desc'],
          'Cash In — Personal money',
        );
        await store.deleteRecord('sales', saleId);
        expect(store.cashBalance, 0);
        expect(store.totalMoneyNow(), 0);
        expect(store.todayEarned(), 0);
        expect(store.col('moneyTxns'), isEmpty);
      },
    );

    test('Cash In into an online pocket raises that account', () async {
      final store = await demoStore();
      await store.addCashIn(source: 'Bank', amount: 3000, pocket: 'JazzCash');
      expect(store.onlineBalance('JazzCash'), 3000);
      expect(store.cashBalance, 0);
      expect(store.totalMoneyNow(), 3000);
    });
  });

  group('Monthly shop expenses', () {
    test('mark/unmark paid, counts, unpaid total, secondary total', () async {
      final store = await demoStore();
      await store.setCashOpening(10000);
      await store.addMonthlyShopExpense(name: 'Rent', amount: 5000);
      await store.addMonthlyShopExpense(name: 'Internet', amount: 2000);
      final month = Ui.monthKey();
      expect(store.monthlyPaidCount(month), (paid: 0, total: 2));
      expect(store.unpaidMonthlyShopExpenses(month), 7000);
      expect(store.secondaryTotal(), 3000);

      final rentId =
          store.monthlyShopExpenses.firstWhere((e) => e['name'] == 'Rent')['id']
              as String;
      final expenseId = await store.markMonthlyPaid(rentId);
      expect(expenseId, isNotNull);
      expect(store.cashBalance, 5000);
      expect(store.monthlyPaidCount(month), (paid: 1, total: 2));
      expect(store.unpaidMonthlyShopExpenses(month), 2000);
      expect(store.secondaryTotal(), 3000);
      // Marking again returns the same payment, no second expense.
      expect(await store.markMonthlyPaid(rentId), expenseId);
      expect(store.col('expenses').length, 1);

      await store.unmarkMonthlyPaid(rentId, month);
      expect(store.cashBalance, 10000);
      expect(store.monthlyPaidCount(month), (paid: 0, total: 2));
      expect(store.unpaidMonthlyShopExpenses(month), 7000);
      expect(store.col('expenses'), isEmpty);
    });

    test('duplicate monthly expense names are refused', () async {
      final store = await demoStore();
      await store.addMonthlyShopExpense(name: 'Rent', amount: 5000);
      expect(
        () => store.addMonthlyShopExpense(name: 'rent', amount: 100),
        throwsArgumentError,
      );
    });

    test('marking paid from an online pocket enforces funds', () async {
      final store = await demoStore();
      await store.addMonthlyShopExpense(name: 'Rent', amount: 5000);
      final rentId = store.monthlyShopExpenses.single['id'] as String;
      await store.setOnlineBalance('Easypaisa', 100);
      expect(
        () => store.markMonthlyPaid(rentId, pocket: 'Easypaisa'),
        throwsA(isA<StateError>()),
      );
      expect(store.col('expenses'), isEmpty);
    });
  });

  group('Deletes reverse money', () {
    test('delete cash sale reverses Cash/Total/Profit', () async {
      final store = await demoStore();
      final saleId = await store.createSale({
        'type': 'product',
        'desc': 'USB Cable',
        'amount': 1200.0,
        'profit': 1200.0,
        'payment': 'Cash',
        'date': Ui.todayKey(),
        'ts': 1,
      });
      expect(saleId, isNotNull);
      expect(store.cashBalance, 1200);
      expect(store.todayEarned(), 1200);
      expect(
        store.describeDelete('sales', saleId!),
        contains('Cash − Rs 1,200'),
      );
      await store.deleteRecord('sales', saleId);
      expect(store.cashBalance, 0);
      expect(store.totalMoneyNow(), 0);
      expect(store.todayEarned(), 0);
      expect(store.col('moneyTxns'), isEmpty);
    });

    test(
      'delete invoice removes linked sales/prints/orders and reverses',
      () async {
        final store = await demoStore();
        final productId = await store.add('stock', {
          'name': 'USB Cable',
          'code': 'AES-1001',
          'category': 'Mobile Accessories',
          'buy': 800.0,
          'sell': 1000.0,
          'qty': 5,
        });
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
            const InvoiceLine(kind: 'service', name: 'CV Design', price: 500),
          ],
          paidNow: 1660,
          pocket: 'Cash',
          customer: 'Ahmed',
          phone: '03161185662',
        );
        expect(store.cashBalance, 1660);
        expect(store.col('stock').first['qty'], 4);
        expect(store.col('printing').length, 1);
        expect(store.col('orders').length, 2); // printing + service lines
        expect(store.col('sales').length, 3);
        final desc = store.describeDelete('invoices', number);
        expect(desc, contains('Removes 3 sale(s)'));
        expect(desc, contains('This cannot be undone.'));
        await store.deleteRecord('invoices', number);
        expect(store.col('invoices'), isEmpty);
        expect(store.col('sales'), isEmpty);
        expect(store.col('printing'), isEmpty);
        expect(store.col('orders'), isEmpty);
        expect(store.col('todos'), isEmpty);
        expect(store.col('moneyTxns'), isEmpty);
        expect(store.cashBalance, 0);
        expect(store.todayEarned(), 0);
        expect(store.col('stock').first['qty'], 5); // stock back
        final customer = store
            .col('customers')
            .firstWhere((c) => c['name'] == 'Ahmed');
        expect(customer['balance'], 0);
        expect(customer['totalSpent'], 0);
      },
    );

    test('deleting an invoice with online + recharge lines leaves no '
        'money behind (A16)', () async {
      final store = await demoStore();
      await store.setCashOpening(9800);
      await store.setOnlineBalance('Easypaisa', 5000);
      await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
      final number = await store.createInvoice(
        lines: [
          const InvoiceLine(
            kind: 'online',
            name: 'Easypaisa Send',
            price: 10,
            txnAmount: 1000,
            provider: 'Easypaisa',
          ),
          const InvoiceLine(
            kind: 'recharge',
            name: 'Jazz Recharge',
            price: 1000,
            provider: 'Jazz',
          ),
        ],
        paidNow: 1010,
        pocket: 'Cash',
      );
      // Online send: Easypaisa -1000, cash +1010. Recharge: load -990,
      // cash +1000 (paid share: 1010 paid, 10 fee share + 1000 recharge).
      expect(store.onlineBalance('Easypaisa'), 4000);
      expect(store.loadBalance('Jazz'), 5120 - 990);
      await store.deleteRecord('invoices', number);
      expect(store.onlineBalance('Easypaisa'), 5000);
      expect(store.loadBalance('Jazz'), 5120);
      expect(store.cashBalance, 9800 - 5000);
      expect(store.col('moneyTxns').length, 1); // only the buy row
      // And the self-heal must NOT resurrect the deleted invoice money.
      final res = await store.moneySelfHeal();
      expect(res['backfilled'], 0);
      expect(store.onlineBalance('Easypaisa'), 5000);
      expect(store.loadBalance('Jazz'), 5120);
    });

    test('deleting a customer never deletes its invoices/sales', () async {
      final store = await demoStore();
      final number = await store.createInvoice(
        lines: [
          const InvoiceLine(kind: 'service', name: 'CV Design', price: 500),
        ],
        paidNow: 500,
        pocket: 'Cash',
        customer: 'Ahmed',
        phone: '03161185662',
      );
      final customerId =
          store.col('customers').firstWhere((c) => c['name'] == 'Ahmed')['id']
              as String;
      final desc = store.describeDelete('customers', customerId);
      expect(desc, contains('used in 1 invoice(s)'));
      expect(desc, contains('those stay'));
      await store.deleteRecord('customers', customerId);
      expect(store.col('customers'), isEmpty);
      expect(store.col('invoices').length, 1);
      expect(store.col('sales').length, 1);
      expect(store.cashBalance, 500);
      expect(store.col('invoices').first['number'], number);
    });

    test('order completion posts even when collect == 0', () async {
      final store = await demoStore();
      final orderId = await store.add('orders', {
        'service': 'CV Design',
        'customer': 'Ahmed',
        'phone': '03161185662',
        'total': 500.0,
        'advance': 500.0,
        'status': 'Pending',
        'payment': 'Cash',
      });
      final saleId = await store.completeOrder(orderId);
      expect(saleId, isNotNull);
      // Amount = collect (0), profit = full total.
      final sale = store.col('sales').firstWhere((s) => s['id'] == saleId);
      expect(sale['amount'], 0);
      expect(sale['profit'], 500);
      expect(store.todayEarned(), 500);
      expect(store.cashBalance, 0);
    });

    test('Cash Close never overwrites balances (Udhar payment kept)', () async {
      final store = await demoStore();
      await store.setCashOpening(1000);
      final customerId = await store.saveCustomer(
        name: 'Ahmed',
        phone: '03161185662',
        balanceDelta: 400,
        spentDelta: 400,
      );
      await store.payUdhar(customerId, 400);
      expect(store.cashBalance, 1400);
      final record = await store.closeDay();
      expect(record, isNotNull);
      expect(record!['closing'], 1400);
      expect(record['income'], 0); // Udhar payment is cash, not earning
      expect(store.cashBalance, 1400); // unchanged by closing
      expect(store.totalMoneyNow(), 1400);
    });
  });

  group('Flat printing rates + Services List', () {
    test('flat maths: B&W 8 pages = 160, Colour 8 pages = 240', () {
      expect(printRateForKind(PrintKind.bw), 20);
      expect(printRateForKind(PrintKind.colour), 30);
      final bw = computePrintPrice(kind: PrintKind.bw, pages: 8);
      expect(bw.total, 160);
      expect(bw.lines, ['8 × Rs 20 = Rs 160']);
      final col = computePrintPrice(kind: PrintKind.colour, pages: 8);
      expect(col.total, 240);
      expect(col.lines, ['8 × Rs 30 = Rs 240']);
      expect(printKindForType('B/W A4'), PrintKind.bw);
      expect(printKindForType('Colour A4'), PrintKind.colour);
      expect(printKindForType('Photocopy'), isNull);
    });

    test(
      'seed services are the real price list; Scanning is not printing',
      () async {
        final store = await demoStore();
        expect(store.printRateForService('B&W print L'), 20);
        expect(store.printRateForService('Color Printing L'), 30);
        expect(store.printRateForService('Photocopy'), 10);
        expect(store.printRateForService('4*6 Photo Printing'), 80);
        expect(store.printRateForService('Passport size photo'), 150);
        expect(store.printRateForService('Scanning'), 20);
        expect(store.printRateForService('No such service'), 0);
        expect(
          store.printingServices().map((s) => s['name']),
          containsAll([
            'B&W print L',
            'Color Printing L',
            'Photocopy',
            '4*6 Photo Printing',
          ]),
        );
        expect(
          store.printingServices().any((s) => s['name'] == 'Scanning'),
          isFalse,
        );
        expect(
          store.nonPrintingServices().any((s) => s['name'] == 'Scanning'),
          isTrue,
        );
      },
    );

    test('print groups order Photo / Colour / B&W', () async {
      final store = await demoStore();
      expect(store.printGroupOf('4*6 Photo Printing'), 'Photo');
      expect(store.printGroupOf('A4 Glossy photo'), 'Photo');
      expect(store.printGroupOf('Passport size photo'), 'Photo');
      expect(store.printGroupOf('Color Printing L'), 'Colour');
      expect(store.printGroupOf('B&W print L'), 'B&W');
      expect(store.printGroupOf('Photocopy'), 'B&W');
      expect(store.printGroupOf('Videography'), '');
      final names = store
          .printingServices()
          .map((s) => s['name'] as String)
          .toList();
      final firstPhoto = names.indexWhere(
        (n) => store.printGroupOf(n) == 'Photo',
      );
      final firstColour = names.indexWhere(
        (n) => store.printGroupOf(n) == 'Colour',
      );
      final firstBw = names.indexWhere((n) => store.printGroupOf(n) == 'B&W');
      expect(firstPhoto, lessThan(firstColour));
      expect(firstColour, lessThan(firstBw));
    });

    test(
      'ensurePrintingServices fixes Scanning + removes old duplicates',
      () async {
        final store = await demoStore();
        store.services.add({
          'id': 'sv-test-1',
          'name': 'Scanning',
          'cat': 'Printing',
          'price': 20.0,
        });
        store.services.add({
          'id': 'sv-test-2',
          'name': 'B&W A4 Print',
          'cat': 'Printing',
          'price': 20.0,
        });
        store.services.add({
          'id': 'sv-test-3',
          'name': 'Colour A4 Print',
          'cat': 'Printing',
          'price': 30.0,
        });
        await store.ensurePrintingServices();
        final scanning = store.services.firstWhere(
          (s) => s['name'] == 'Scanning',
        );
        expect(scanning['cat'], 'Online Services');
        expect(store.services.any((s) => s['name'] == 'B&W A4 Print'), isFalse);
        expect(
          store.services.any((s) => s['name'] == 'Colour A4 Print'),
          isFalse,
        );
        expect(
          store.services.where((s) => s['name'] == 'B&W print L').length,
          1,
        );
      },
    );

    test('dashboard view + font persist in the profile', () async {
      final store = await demoStore();
      expect(store.dashboardView, 'current');
      expect(store.fontFamily, 'Poppins');
      await store.setDashboardView('expenses');
      await store.setFontFamily('Outfit');
      expect(store.dashboardView, 'expenses');
      expect(store.fontFamily, 'Outfit');
      expect(store.profile['dashboardView'], 'expenses');
      expect(store.profile['fontFamily'], 'Outfit');
      final json = store.exportJson();
      expect(json, contains('"dashboardView": "expenses"'));
      expect(json, contains('"fontFamily": "Outfit"'));
    });
  });
}
