import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/customers.dart';
import '../core/firebase_ready.dart';
import '../core/logic.dart';
import '../core/printing_rates.dart';
import '../core/theme.dart';

/// Collections stored under `users/{uid}/...` in Firestore.
/// In offline demo mode the same lists live only in memory on this device
/// (clearly labelled in the UI — nothing is faked as synced).
const kCollections = [
  'stock',
  'sales',
  'orders',
  'todos',
  'customers',
  'cashDays',
  'expenses',
  'vendors',
  'rechargePkgs',
  'etxns',
  'printing',
];

const kSeedServices = [
  ('Videography', 'Videography'),
  ('Digital Marketing', 'Digital Marketing'),
  ('Social Media Designing', 'Design'),
  ('YouTube Thumbnail', 'Design'),
  ('CV Designing', 'Design'),
  ('Online Apply', 'Online Services'),
  ('Photo Printing', 'Printing'),
  ('Photocopy', 'Printing'),
  ('Scanning', 'Online Services'),
];

const kStockCategories = [
  'Mobile Accessories',
  'Stationery',
  'Printing',
  'Electronics',
  'Other',
];

/// Printing rate card — rates start at 0 (no prices invented from v15;
/// the shop sets its own rates in the Printing screen).
const kPrintTypes = [
  'B/W A4',
  'Colour A4',
  'Photo Print',
  'Photocopy',
  'Scanning',
  'ID Card Print',
  'Banner / Flex',
  'Visiting Cards',
];

class ShopStore extends ChangeNotifier {
  /// [firebaseReady] comes from `FirebaseReadiness.ready`: true only after
  /// a successful `Firebase.initializeApp`. When false, NO Firestore call
  /// is ever made (see [_online]) — the store is in-memory/local only, so
  /// the app cannot crash with `core/no-app` on Android.
  ShopStore({required this.demo, this.uid, this.firebaseReady = false});

  final bool demo;
  final String? uid;
  final bool firebaseReady;

  /// True only when this store may touch Firestore at all.
  bool get _online => !demo && firebaseReady;

  /// Sync state for the AppBar pill. [_everSynced] is set only after a
  /// real successful Firestore read/write — never faked.
  bool lastSyncFailed = false;
  bool _everSynced = false;

  SyncStatus get syncStatus => syncStatusFor(
    demo: demo,
    firebaseReady: firebaseReady,
    everSynced: _everSynced,
    lastSyncFailed: lastSyncFailed,
  );

  /// Tap-to-retry from the sync pill: re-attempts a real Firestore read.
  /// Does nothing while offline/demo. Returns true when sync recovered.
  Future<bool> retrySync() async {
    if (!_online) return false;
    try {
      await _loadFromFirestore();
      _everSynced = true;
      lastSyncFailed = false;
      notifyListeners();
      return true;
    } catch (_) {
      lastSyncFailed = true;
      notifyListeners();
      return false;
    }
  }

  bool loading = true;
  bool seeded = false;

  final Map<String, List<Map<String, dynamic>>> _cols = {
    for (final c in kCollections) c: [],
  };

  /// Extra single-doc data kept in memory: services list, profile,
  /// commission rates, printing rates.
  List<Map<String, dynamic>> services = [];
  Map<String, dynamic> profile = {
    'name': 'Afzal E Services',
    'address': 'Near NADRA, Garhi Kapoora, Kot Doulat Zai, Mardan',
    'phone': '03161185662',
    'tagline': 'Videography • Digital Marketing • CV Design • Printing • Easypaisa/JazzCash',
  };
  Map<String, dynamic> etRates = {'send': 10.0, 'withdraw': 20.0};
  Map<String, dynamic> printRates = {for (final t in kPrintTypes) t: 0.0};

  /// Tiered printing rate card (Phase 3): B&W 20/10, Colour 25/20 —
  /// editable in Settings → Printing Rates, never hard-coded into a bill.
  /// The legacy per-type [printRates] still prices the other print types
  /// (Photo Print, Photocopy, …) per unit; B/W A4 and Colour A4 are priced
  /// from this card via computePrintPrice.
  PrintRateCard printRateCard = const PrintRateCard();
  String thankYouTemplate = 'classic';

  List<Map<String, dynamic>> col(String name) => _cols[name] ?? [];

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _ref(String name) =>
      _db.collection('users').doc(uid).collection(name);

  DocumentReference<Map<String, dynamic>> _profileRef() =>
      _db.collection('users').doc(uid).collection('shopProfile').doc('main');

  static String newId(String prefix) =>
      '$prefix-${DateTime.now().millisecondsSinceEpoch}';

  Future<void> init() async {
    loading = true;
    notifyListeners();
    if (!_online) {
      // Demo mode, or Firebase never initialised (e.g. web appId on
      // Android): local data only, never touch Firestore.
      _seedLocal();
    } else {
      try {
        await _loadFromFirestore();
        _everSynced = true;
        lastSyncFailed = false;
      } catch (_) {
        // Offline: Firestore persistent cache serves reads; try once more.
        try {
          await _loadFromFirestore();
          _everSynced = true;
          lastSyncFailed = false;
        } catch (_) {
          lastSyncFailed = true;
        }
      }
      if (services.isEmpty && col('stock').isEmpty) {
        await _seedFirestore();
      }
    }
    loading = false;
    notifyListeners();
  }

  Future<void> _loadFromFirestore() async {
    for (final c in kCollections) {
      final snap = await _ref(c).get();
      _cols[c] = snap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
    }
    final prof = await _profileRef().get();
    if (prof.exists && prof.data() != null) {
      final d = prof.data()!;
      if (d['profile'] is Map) {
        profile = Map<String, dynamic>.from(d['profile'] as Map);
      }
      if (d['services'] is List) {
        services = (d['services'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      if (d['etRates'] is Map) {
        etRates = Map<String, dynamic>.from(d['etRates'] as Map);
      }
      if (d['printRates'] is Map) {
        printRates = Map<String, dynamic>.from(d['printRates'] as Map);
      }
      if (d['printRateCard'] is Map) {
        printRateCard = PrintRateCard.fromMap(
          Map<String, dynamic>.from(d['printRateCard'] as Map),
        );
      }
      if (d['thankYouTemplate'] is String) {
        thankYouTemplate = d['thankYouTemplate'] as String;
      }
    }
  }

  Future<void> _saveProfileDoc() async {
    if (!_online) return;
    await _profileRef().set({
      'profile': profile,
      'services': services,
      'etRates': etRates,
      'printRates': printRates,
      'printRateCard': printRateCard.toMap(),
      'thankYouTemplate': thankYouTemplate,
    }, SetOptions(merge: true));
  }

  Future<void> saveProfile() async {
    await _saveProfileDoc();
    notifyListeners();
  }

  Future<void> _seedFirestore() async {
    services = [
      for (final (name, cat) in kSeedServices)
        {'id': newId('sv'), 'name': name, 'cat': cat, 'price': 0.0},
    ];
    await _saveProfileDoc();
    seeded = true;
  }

  void _seedLocal() {
    services = [
      for (final (name, cat) in kSeedServices)
        {'id': newId('sv'), 'name': name, 'cat': cat, 'price': 0.0},
    ];
    seeded = true;
  }

  // ---------- generic CRUD ----------

  Future<String> add(String coll, Map<String, dynamic> data) async {
    final id = data['id'] as String? ?? newId(coll);
    final row = {'id': id, ...data};
    _cols[coll]!.add(row);
    notifyListeners();
    if (_online) {
      try {
        await _ref(coll).doc(id).set(_firestoreSafe(row));
        _everSynced = true;
      } catch (_) {
        // Queued by the persistent cache; local list already updated.
        lastSyncFailed = true;
      }
    }
    return id;
  }

  Future<void> update(
    String coll,
    String id,
    Map<String, dynamic> patch,
  ) async {
    final list = _cols[coll]!;
    final i = list.indexWhere((e) => e['id'] == id);
    if (i >= 0) {
      list[i] = {...list[i], ...patch};
      notifyListeners();
    }
    if (_online) {
      try {
        await _ref(coll).doc(id).update(_firestoreSafe(patch));
        _everSynced = true;
      } catch (_) {
        lastSyncFailed = true;
      }
    }
  }

  Future<void> remove(String coll, String id) async {
    _cols[coll]!.removeWhere((e) => e['id'] == id);
    notifyListeners();
    if (_online) {
      try {
        await _ref(coll).doc(id).delete();
        _everSynced = true;
      } catch (_) {
        lastSyncFailed = true;
      }
    }
  }

  Map<String, dynamic> _firestoreSafe(Map<String, dynamic> m) {
    final out = <String, dynamic>{};
    m.forEach((k, v) {
      if (v is DateTime) {
        out[k] = v.millisecondsSinceEpoch;
      } else {
        out[k] = v;
      }
    });
    return out;
  }

  /// Adjust a stock item's qty by [delta] using FieldValue.increment on
  /// Firestore (and locally). Also stamps lastSoldAt when selling.
  Future<void> adjustStock(
    String productId,
    int delta, {
    bool sold = false,
  }) async {
    final list = _cols['stock']!;
    final i = list.indexWhere((e) => e['id'] == productId);
    if (i >= 0) {
      final cur = (list[i]['qty'] as num?)?.toInt() ?? 0;
      list[i]['qty'] = cur + delta;
      if (sold) list[i]['lastSoldAt'] = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    }
    if (_online) {
      try {
        await _ref('stock').doc(productId).update({
          'qty': FieldValue.increment(delta),
          if (sold) 'lastSoldAt': DateTime.now().millisecondsSinceEpoch,
        });
        _everSynced = true;
      } catch (_) {
        lastSyncFailed = true;
      }
    }
  }

  // ---------- permanent customers (Phase 3) ----------

  /// Search permanent customers by name or phone (from 2 letters).
  List<Map<String, dynamic>> findCustomers(String query) =>
      searchCustomers(col('customers'), query);

  /// Creates or updates a permanent customer, MERGED BY PHONE NUMBER:
  /// a sale for a phone that already exists updates that customer (name /
  /// address / last payment refreshed, balance + total spent accumulate)
  /// instead of creating a duplicate row. Returns the customer id.
  /// A customer with no phone merges by exact name instead.
  Future<String> saveCustomer({
    required String name,
    String phone = '',
    String address = '',
    double balanceDelta = 0,
    double spentDelta = 0,
    String payment = '',
  }) async {
    final incoming = {
      'name': name.trim(),
      'phone': phone.trim(),
      'address': address.trim(),
      'balance': balanceDelta,
      'totalSpent': spentDelta,
      'lastPayment': payment,
      'lastVisit': Ui.todayKey(),
      'date': Ui.todayKey(),
    };
    final existing = findMergeTarget(col('customers'), incoming);
    if (existing != null) {
      final merged = mergeCustomerRecord(existing, incoming);
      await update('customers', existing['id'] as String, merged);
      return existing['id'] as String;
    }
    return add('customers', {
      ...incoming,
      'balance': balanceDelta,
      'totalSpent': spentDelta,
    });
  }

  // ---------- sales / orders ----------

  /// Creates a sale unless one already exists for [orderId]
  /// (duplicate-sale guard). Returns the sale id, or null if blocked.
  Future<String?> createSale(Map<String, dynamic> sale) async {
    final orderId = sale['orderId'] as String? ?? '';
    if (!canCreateSaleForOrder(
      orderId,
      col('sales').map((s) => (s['orderId'] as String?) ?? ''),
    )) {
      return null;
    }
    return add('sales', sale);
  }

  /// Marks an order Completed. Creates the linked sale exactly once
  /// (guarded), marks any linked to-do done, and returns the sale id
  /// (or the existing one) so the UI can show the Thank You card.
  Future<String?> completeOrder(String orderId) async {
    final orders = col('orders');
    final i = orders.indexWhere((e) => e['id'] == orderId);
    if (i < 0) return null;
    final order = orders[i];
    String? saleId;
    final total = (order['total'] as num?)?.toDouble() ?? 0;
    if (total > 0) {
      saleId = await createSale({
        'orderId': orderId,
        'type': 'service',
        'desc': order['service'] ?? order['jobName'] ?? 'Service order',
        'customer': order['customer'] ?? '',
        'phone': order['phone'] ?? '',
        'amount': total,
        'profit': total,
        'date': Ui.todayKey(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
      // If a sale already existed for this order, reuse it.
      saleId ??= col('sales')
          .where((s) => s['orderId'] == orderId)
          .map((s) => s['id'] as String)
          .firstOrNull;
    }
    await update('orders', orderId, {'status': 'Completed'});
    final todoId = order['todoId'] as String?;
    if (todoId != null && todoId.isNotEmpty) {
      await update('todos', todoId, {'done': true});
    }
    return saleId;
  }

  /// Adds a to-do linked to an order.
  Future<String> addTodoForOrder(Map<String, dynamic> order) async {
    final id = await add('todos', {
      'customer': order['customer'] ?? '',
      'service': order['service'] ?? order['jobName'] ?? 'Order',
      'price': (order['total'] as num?)?.toDouble() ?? 0.0,
      'priority': 'Med',
      'done': false,
      'date': Ui.todayKey(),
      'orderId': order['id'] ?? '',
      'phone': order['phone'] ?? '',
    });
    if ((order['id'] as String?)?.isNotEmpty == true) {
      await update('orders', order['id'] as String, {'todoId': id});
    }
    return id;
  }

  // ---------- derived figures ----------

  double _sum(Iterable<Map<String, dynamic>> rows, String key) =>
      rows.fold(0, (a, e) => a + ((e[key] as num?)?.toDouble() ?? 0));

  List<Map<String, dynamic>> salesOn(String date) =>
      col('sales').where((s) => s['date'] == date).toList();

  List<Map<String, dynamic>> salesInMonth(String month) =>
      col('sales')
          .where((s) => (s['date'] as String? ?? '').startsWith(month))
          .toList();

  /// Today revenue = sum of amounts (turnover) of today's sales.
  double todayRevenue() => _sum(salesOn(Ui.todayKey()), 'amount');

  /// Month profit = sum of profit fields (online/recharge contribute
  /// commission only — see logic.turnoverProfitFor).
  double monthProfit() => _sum(salesInMonth(Ui.monthKey()), 'profit');

  double monthTurnover() => _sum(salesInMonth(Ui.monthKey()), 'amount');

  int pendingOrders() =>
      col('orders').where((o) => o['status'] != 'Completed').length;

  List<Map<String, dynamic>> lowStock() =>
      col('stock')
          .where((p) => isLowStock((p['qty'] as num?)?.toInt() ?? 0))
          .toList();

  List<Map<String, dynamic>> deadStock() {
    final now = DateTime.now();
    return col('stock').where((p) {
      final last = p['lastSoldAt'] as int?;
      final created = p['createdAt'] as int?;
      final base = last != null
          ? DateTime.fromMillisecondsSinceEpoch(last)
          : (created != null
                ? DateTime.fromMillisecondsSinceEpoch(created)
                : now);
      return isDeadStock(base, now: now);
    }).toList();
  }

  /// Revenue per day for the last 7 days (oldest first).
  List<({String label, double amount})> last7DaysRevenue() {
    final out = <({String label, double amount})>[];
    final now = DateTime.now();
    for (var d = 6; d >= 0; d--) {
      final day = now.subtract(Duration(days: d));
      final key =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      out.add((
        label: '${day.day}/${day.month}',
        amount: _sum(salesOn(key), 'amount'),
      ));
    }
    return out;
  }

  /// Top services by month revenue.
  List<({String name, double amount})> topServices() {
    final map = <String, double>{};
    for (final s in salesInMonth(Ui.monthKey())) {
      if (s['type'] == 'service' || s['type'] == 'printing') {
        final k = (s['desc'] as String?) ?? 'Service';
        map[k] = (map[k] ?? 0) + ((s['amount'] as num?)?.toDouble() ?? 0);
      }
    }
    final list = map.entries.map((e) => (name: e.key, amount: e.value)).toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));
    return list.take(5).toList();
  }

  // ---------- backup / restore ----------

  String exportJson() {
    final data = <String, dynamic>{
      'profile': profile,
      'services': services,
      'etRates': etRates,
      'printRates': printRates,
      'printRateCard': printRateCard.toMap(),
      'thankYouTemplate': thankYouTemplate,
      for (final c in kCollections) c: col(c),
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  Future<void> restoreJson(String jsonText) async {
    final data = jsonDecode(jsonText) as Map<String, dynamic>;
    if (data['profile'] is Map) {
      profile = Map<String, dynamic>.from(data['profile'] as Map);
    }
    if (data['services'] is List) {
      services = (data['services'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    if (data['etRates'] is Map) {
      etRates = Map<String, dynamic>.from(data['etRates'] as Map);
    }
    if (data['printRates'] is Map) {
      printRates = Map<String, dynamic>.from(data['printRates'] as Map);
    }
    if (data['printRateCard'] is Map) {
      printRateCard = PrintRateCard.fromMap(
        Map<String, dynamic>.from(data['printRateCard'] as Map),
      );
    }
    for (final c in kCollections) {
      if (data[c] is List) {
        final rows = (data[c] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        // Replace local lists; push to Firestore when signed in + ready.
        _cols[c] = rows;
        if (_online) {
          for (final row in rows) {
            final id = row['id'] as String? ?? newId(c);
            try {
              await _ref(c).doc(id).set(_firestoreSafe(row));
            } catch (_) {
              lastSyncFailed = true;
            }
          }
        }
      }
    }
    await _saveProfileDoc();
    notifyListeners();
  }
}
