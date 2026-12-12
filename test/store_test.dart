import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Store integrity in offline demo mode (no Firebase touched):
/// a sale must never be lost or double-counted.
void main() {
  Future<ShopStore> demoStore() async {
    final store = ShopStore(demo: true);
    await store.init();
    return store;
  }

  test('stock increment/decrement does not lose a sale', () async {
    final store = await demoStore();
    final id = await store.add('stock', {
      'name': 'USB Cable',
      'code': 'AES-1001',
      'category': 'Mobile Accessories',
      'buy': 150.0,
      'sell': 250.0,
      'qty': 5,
    });

    // Sell one: qty drops by exactly 1 and the sale is recorded once.
    await store.adjustStock(id, -1, sold: true);
    final afterSale = store.col('stock').firstWhere((p) => p['id'] == id);
    expect(afterSale['qty'], 4);

    final saleId = await store.createSale({
      'orderId': 'ord-1',
      'type': 'product',
      'desc': 'USB Cable',
      'amount': 250.0,
      'profit': 100.0,
      'date': '2026-12-11',
      'ts': 1,
    });
    expect(saleId, isNotNull);
    expect(store.col('sales').length, 1);

    // Stock-In restores the same item, never a duplicate row.
    await store.adjustStock(id, 1);
    expect(store.col('stock').firstWhere((p) => p['id'] == id)['qty'], 5);
    expect(store.col('stock').where((p) => p['id'] == id).length, 1);
  });

  test(
    'duplicate-sale guard: same orderId can never create two sales',
    () async {
      final store = await demoStore();
      final sale = {
        'orderId': 'ord-9',
        'type': 'service',
        'desc': 'CV Design',
        'amount': 500.0,
        'profit': 500.0,
        'date': '2026-12-11',
        'ts': 1,
      };
      expect(await store.createSale(sale), isNotNull);
      expect(await store.createSale(sale), isNull);
      expect(
        store.col('sales').where((s) => s['orderId'] == 'ord-9').length,
        1,
      );
    },
  );

  test('completeOrder creates the linked sale exactly once', () async {
    final store = await demoStore();
    final orderId = await store.add('orders', {
      'service': 'CV Design',
      'customer': 'Ahmed',
      'phone': '03161185662',
      'total': 500.0,
      'status': 'Pending',
    });
    final first = await store.completeOrder(orderId);
    final second = await store.completeOrder(orderId);
    expect(first, isNotNull);
    expect(second, first); // re-completing reuses the existing sale
    expect(store.col('sales').where((s) => s['orderId'] == orderId).length, 1);
    expect(
      store.col('orders').firstWhere((o) => o['id'] == orderId)['status'],
      'Completed',
    );
  });

  test('offline demo store never reports Synced', () async {
    final store = await demoStore();
    expect(store.syncStatus.toString(), contains('offline'));
    expect(await store.retrySync(), isFalse);
  });

  test('export/restore round-trip keeps ledger balances', () async {
    final store = await demoStore();
    await store.setCashOpening(9800);
    await store.setLoadOpening('Jazz', 2000);
    await store.buyLoad(company: 'Jazz', invested: 5000, worth: 5120);
    final json = store.exportJson();

    final restored = await demoStore();
    await restored.restoreJson(json);
    expect(restored.cashBalance, 4800);
    expect(restored.loadBalance('Jazz'), 7120);
    expect(restored.totalMoneyNow(), 11920);
    expect(restored.todayEarned(), 120);
  });
}
