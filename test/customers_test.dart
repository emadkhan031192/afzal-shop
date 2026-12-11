import 'package:afzal_shop_app/core/customers.dart';
import 'package:afzal_shop_app/data/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Permanent customers (Phase 3): autocomplete search (name from 2
/// letters, or phone digits) and merge-by-phone — saving a sale for a
/// phone that already exists updates the customer, never duplicates.
void main() {
  final customers = [
    {
      'id': 'cus-1',
      'name': 'Ahmed Khan',
      'phone': '03161185662',
      'address': 'Garhi Kapura',
      'balance': 500.0,
      'totalSpent': 2500.0,
      'lastVisit': '2026-12-10',
      'lastPayment': 'Cash',
    },
    {
      'id': 'cus-2',
      'name': 'Bilal Ahmed',
      'phone': '03331234567',
      'address': '',
      'balance': 0.0,
      'totalSpent': 800.0,
      'lastVisit': '2026-12-09',
      'lastPayment': 'JazzCash',
    },
    {
      'id': 'cus-3',
      'name': 'No Phone Customer',
      'phone': '',
      'address': 'Mardan',
      'balance': 0.0,
      'totalSpent': 100.0,
      'lastVisit': '2026-12-08',
      'lastPayment': '',
    },
  ];

  group('searchCustomers — autocomplete', () {
    test('needs at least 2 letters', () {
      expect(searchCustomers(customers, ''), isEmpty);
      expect(searchCustomers(customers, 'A'), isEmpty);
    });

    test('matches by name from 2 letters', () {
      final hits = searchCustomers(customers, 'Ah');
      expect(hits.map((c) => c['id']), containsAll(['cus-1', 'cus-2']));
    });

    test('name match is case-insensitive', () {
      expect(searchCustomers(customers, 'bilal').map((c) => c['id']), [
        'cus-2',
      ]);
    });

    test('matches by phone digits, not just name', () {
      expect(searchCustomers(customers, '161185662').map((c) => c['id']), [
        'cus-1',
      ]);
      expect(searchCustomers(customers, '0333').map((c) => c['id']), ['cus-2']);
    });

    test('phone with country code still matches', () {
      expect(searchCustomers(customers, '923161185662').map((c) => c['id']), [
        'cus-1',
      ]);
    });

    test('no match returns empty', () {
      expect(searchCustomers(customers, 'Zz'), isEmpty);
      expect(searchCustomers(customers, '99999'), isEmpty);
    });
  });

  group('merge by phone', () {
    test('same phone, different format, is the same customer', () {
      expect(customerPhoneKey('03161185662'), customerPhoneKey('923161185662'));
      expect(
        customerPhoneKey('0316-118-5662'),
        customerPhoneKey('03161185662'),
      );
      expect(customerPhoneKey(''), isEmpty);
    });

    test('findMergeTarget finds by phone first', () {
      final target = findMergeTarget(customers, {
        'name': 'Ahmed K',
        'phone': '923161185662',
      });
      expect(target?['id'], 'cus-1');
    });

    test('findMergeTarget falls back to exact name when no phone', () {
      final target = findMergeTarget(customers, {
        'name': 'No Phone Customer',
        'phone': '',
      });
      expect(target?['id'], 'cus-3');
    });

    test('a genuinely new customer has no merge target', () {
      expect(
        findMergeTarget(customers, {
          'name': 'New Person',
          'phone': '03009998888',
        }),
        isNull,
      );
    });

    test('mergeCustomerRecord adds balance/spent, keeps the id', () {
      final merged = mergeCustomerRecord(customers[0], {
        'name': 'Ahmed Khan',
        'phone': '03161185662',
        'address': 'New Address',
        'balance': 200.0,
        'totalSpent': 700.0,
        'lastPayment': 'Easypaisa',
        'lastVisit': '2026-12-11',
      });
      expect(merged['id'], 'cus-1');
      expect(merged['balance'], 700.0); // 500 + 200
      expect(merged['totalSpent'], 3200.0); // 2500 + 700
      expect(merged['address'], 'New Address');
      expect(merged['lastPayment'], 'Easypaisa');
      expect(merged['lastVisit'], '2026-12-11');
    });
  });

  group('ShopStore.saveCustomer — end to end, offline demo mode', () {
    Future<ShopStore> demoStore() async {
      final store = ShopStore(demo: true);
      await store.init();
      return store;
    }

    test('second sale for the same phone updates, never duplicates', () async {
      final store = await demoStore();
      final id1 = await store.saveCustomer(
        name: 'Ahmed Khan',
        phone: '03161185662',
        address: 'Garhi Kapura',
        balanceDelta: 500,
        spentDelta: 1500,
        payment: 'Cash',
      );
      expect(store.col('customers').length, 1);
      final id2 = await store.saveCustomer(
        name: 'Ahmed Khan',
        phone: '923161185662', // same number, country-code format
        balanceDelta: 200,
        spentDelta: 700,
        payment: 'Easypaisa',
      );
      expect(id2, id1);
      expect(store.col('customers').length, 1);
      final c = store.col('customers').first;
      expect(c['balance'], 700.0);
      expect(c['totalSpent'], 2200.0);
      expect(c['lastPayment'], 'Easypaisa');
    });

    test('different phones are different customers', () async {
      final store = await demoStore();
      await store.saveCustomer(name: 'A', phone: '03001111111');
      await store.saveCustomer(name: 'B', phone: '03002222222');
      expect(store.col('customers').length, 2);
    });

    test('findCustomers searches the store list', () async {
      final store = await demoStore();
      await store.saveCustomer(name: 'Ahmed Khan', phone: '03161185662');
      await store.saveCustomer(name: 'Bilal Ahmed', phone: '03331234567');
      expect(store.findCustomers('Ah').length, 2);
      expect(store.findCustomers('0333').length, 1);
      expect(store.findCustomers('A'), isEmpty); // under 2 letters
    });
  });
}
