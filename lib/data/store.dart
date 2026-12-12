import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/customers.dart';
import '../core/firebase_ready.dart';
import '../core/logic.dart';
import '../core/money.dart';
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
  // Phase 4 — Money Plan.
  'loadTxns',
  'onlineAccounts',
  'invoices',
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

  /// Phase 4 — Money Plan settings + live balances. All opening balances
  /// default to 0 — never invented. Persisted in the profile doc under
  /// 'money' so it syncs like the rest of the profile.
  /// Shape: {
  ///   'cashBalance': 0.0, 'cashOpening': 0.0,
  ///   'loadBalances': {company: balance},
  ///   'onlineRates': {'send': 10.0, 'withdraw': 20.0},
  ///   'commissionPacks': [{'company':'Zong','pack':250,'deduct':230}, ...],
  /// }
  /// Online account balances live in the 'onlineAccounts' collection
  /// (one row per account: name / opening / balance), NOT here, so each
  /// account has its own history.
  Map<String, dynamic> money = {
    'cashBalance': 0.0,
    'cashOpening': 0.0,
    'loadBalances': <String, dynamic>{},
    'onlineRates': {'send': 10.0, 'withdraw': 20.0},
    'commissionPacks': <Map<String, dynamic>>[],
  };

  List<Map<String, dynamic>> col(String name) => _cols[name] ?? [];

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _ref(String name) =>
      _db.collection('users').doc(uid).collection(name);

  DocumentReference<Map<String, dynamic>> _profileRef() =>
      _db.collection('users').doc(uid).collection('shopProfile').doc('main');

  static int _idSeq = 0;

  /// Unique id. A per-process counter suffix is essential: several rows
  /// are often created in the same millisecond (e.g. the four default
  /// online accounts seeded at startup), and a bare timestamp id would
  /// collide — `update()` matches the FIRST row with an id, so a later
  /// row's balance update would silently land on the wrong row.
  static String newId(String prefix) =>
      '$prefix-${DateTime.now().millisecondsSinceEpoch}-${_idSeq++}';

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
    // Phase 4: the four online accounts always exist (opening 0). Adding
    // them here — after load, before the UI shows — keeps old installs
    // (which predate onlineAccounts) working without a migration screen.
    for (final name in kDefaultOnlineAccounts) {
      final exists = col('onlineAccounts')
          .any((a) => (a['name'] as String?) == name);
      if (!exists) {
        await add('onlineAccounts', {
          'name': name,
          'opening': 0.0,
          'balance': 0.0,
          'date': Ui.todayKey(),
        });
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
      if (d['money'] is Map) {
        money = Map<String, dynamic>.from(d['money'] as Map);
        money['loadBalances'] = Map<String, dynamic>.from(
          (money['loadBalances'] as Map?) ?? <String, dynamic>{},
        );
        money['onlineRates'] = Map<String, dynamic>.from(
          (money['onlineRates'] as Map?) ?? {'send': 10.0, 'withdraw': 20.0},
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
      'money': money,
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

  // ---------- Phase 4 — Money Plan ----------

  double get cashBalance => (money['cashBalance'] as num?)?.toDouble() ?? 0;
  double get cashOpening => (money['cashOpening'] as num?)?.toDouble() ?? 0;

  Map<String, dynamic> get _loadBalances => Map<String, dynamic>.from(
    (money['loadBalances'] as Map?) ?? <String, dynamic>{},
  );

  double loadBalance(String company) =>
      (_loadBalances[company] as num?)?.toDouble() ?? 0;

  double loadTotal() => kLoadCompanies.fold(0.0, (a, c) => a + loadBalance(c));

  double onlineBalance(String name) {
    final row = col('onlineAccounts')
        .where((a) => (a['name'] as String?) == name)
        .firstOrNull;
    return (row?['balance'] as num?)?.toDouble() ?? 0;
  }

  double onlineTotal() =>
      col('onlineAccounts')
          .fold(0.0, (a, e) => a + ((e['balance'] as num?)?.toDouble() ?? 0));

  double totalMoneyNow() => totalMoney(
    cash: cashBalance,
    loadTotal: loadTotal(),
    onlineTotal: onlineTotal(),
  );

  /// Today's earned = sum of today's sales 'profit' (product margin, full
  /// service/printing fee, load commission, online fee). Buy Load is NOT
  /// earned — it only converts cash into load balance.
  double todayEarned() => _sum(salesOn(Ui.todayKey()), 'profit');

  double todayExpenses() =>
      _sum(col('expenses').where((e) => e['date'] == Ui.todayKey()), 'amount');

  double todayProfit() =>
      profitToday(earnedToday: todayEarned(), expensesToday: todayExpenses());

  // ---------- Phase 4.1 — by-date figures (date filter bars) ----------
  // Balances (cash / load / online) are LIVE and stay live — only the
  // dated figures below move when the user picks a previous date.

  /// Rows of [coll] whose 'date' is exactly [date].
  List<Map<String, dynamic>> rowsOn(String coll, String date) =>
      col(coll).where((r) => r['date'] == date).toList();

  /// Revenue (turnover) on one date.
  double revenueOn(String date) => _sum(salesOn(date), 'amount');

  /// Earned (profit) on one date.
  double earnedOn(String date) => _sum(salesOn(date), 'profit');

  /// Expenses on one date.
  double expensesOn(String date) =>
      _sum(col('expenses').where((e) => e['date'] == date), 'amount');

  /// Profit (earned − expenses) on one date.
  double profitOn(String date) =>
      profitToday(earnedToday: earnedOn(date), expensesToday: expensesOn(date));

  Future<void> _setCash(double value) async {
    money['cashBalance'] = roundMoney(value);
    await _saveProfileDoc();
    notifyListeners();
  }

  Future<void> _setLoad(String company, double value) async {
    final balances = _loadBalances;
    balances[company] = roundMoney(value);
    money['loadBalances'] = balances;
    await _saveProfileDoc();
    notifyListeners();
  }

  Future<void> _setAccountBalance(String name, double value) async {
    final row = col('onlineAccounts')
        .where((a) => (a['name'] as String?) == name)
        .firstOrNull;
    if (row == null) {
      await add('onlineAccounts', {
        'name': name,
        'opening': 0.0,
        'balance': roundMoney(value),
        'date': Ui.todayKey(),
      });
    } else {
      await update('onlineAccounts', row['id'] as String, {
        'balance': roundMoney(value),
      });
    }
  }

  /// Buy Load: Cash −Invested, load[company] +Worth. Returns the bonus.
  /// Throws [ArgumentError] on non-positive invested / negative worth.
  Future<double> buyLoad({
    required String company,
    required double invested,
    required double worth,
  }) async {
    if (invested <= 0) throw ArgumentError('Invested amount must be > 0.');
    if (worth < 0) throw ArgumentError('Worth received cannot be negative.');
    final result = buyLoadMath(invested: invested, worth: worth);
    await _setCash(cashBalance - invested);
    await _setLoad(company, loadBalance(company) + worth);
    await add('loadTxns', {
      'kind': 'buy',
      'company': company,
      'invested': invested,
      'worth': worth,
      'bonus': result.bonus,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    return result.bonus;
  }

  /// End-of-day Sell Load (ONE entry for the whole day).
  ///
  /// Phase 4.1 — two-input form: the user enters only Sold and
  /// Commission. Stored exactly as before (given=Sold,
  /// deducted=Sold−Commission, cashReceived=Sold) so history, Reports
  /// and Cash Close keep working unchanged.
  ///
  /// Returns null on success, or the validation error string when
  /// Commission > Sold — in that case NOTHING is saved.
  Future<String?> sellLoadSimple({
    required String company,
    required double sold,
    required double commission,
  }) async {
    final error = validateSellLoadSimple(sold: sold, commission: commission);
    if (error != null) return error;
    final deducted = roundMoney(sold - commission);
    return sellLoadDay(
      given: sold,
      deducted: deducted,
      commission: commission,
      cashReceived: sold,
      deductedByCompany: {company: deducted},
    );
  }

  /// End-of-day Sell Load (ONE entry for the whole day), full 4-number
  /// form — kept for the stored model and for tests. The Sell Load
  /// screen now calls [sellLoadSimple] instead.
  ///
  /// Returns null on success, or the validation error string when the
  /// numbers do not add up — in that case NOTHING is saved (no balance
  /// moves, no record). [deductedByCompany] splits the deducted amount
  /// across companies; it must add up to [deducted].
  Future<String?> sellLoadDay({
    required double given,
    required double deducted,
    required double commission,
    required double cashReceived,
    required Map<String, double> deductedByCompany,
    String customer = '',
    String phone = '',
  }) async {
    final error = validateSellLoad(
      given: given,
      deducted: deducted,
      commission: commission,
      cashReceived: cashReceived,
    );
    if (error != null) return error;
    final splitTotal = deductedByCompany.values.fold(0.0, (a, v) => a + v);
    if ((splitTotal - deducted).abs() > 0.01) {
      return 'Per-company deducted (${splitTotal.toStringAsFixed(0)}) does '
          'not add up to total Deducted (${deducted.toStringAsFixed(0)}). '
          'Nothing was saved.';
    }
    final effects = sellLoadEffects(
      deducted: deducted,
      cashReceived: cashReceived,
      commission: commission,
    );
    for (final entry in deductedByCompany.entries) {
      if (entry.value > 0) {
        await _setLoad(entry.key, loadBalance(entry.key) + (-entry.value));
      }
    }
    await _setCash(cashBalance + effects.cashDelta);
    await add('loadTxns', {
      'kind': 'sell',
      'company': deductedByCompany.keys.join(', '),
      'given': given,
      'deducted': deducted,
      'commission': commission,
      'cashReceived': cashReceived,
      'customer': customer,
      'phone': phone,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    // Sale row so Reports / Dashboard see it: turnover = given (cash
    // collected), profit = commission only.
    await createSale({
      'type': 'load',
      'desc': 'Load sold (end of day)',
      'customer': customer,
      'phone': phone,
      'amount': given,
      'profit': commission,
      'payment': 'Cash',
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    return null;
  }

  /// End-of-day Load Summary for [date]: purchased / given / deducted /
  /// remaining / bonus / commission / cash collected.
  Map<String, double> loadDaySummary(String date) {
    final txns = col('loadTxns').where((t) => t['date'] == date);
    double sum(String kind, String key) => txns
        .where((t) => t['kind'] == kind)
        .fold(0.0, (a, e) => a + ((e[key] as num?)?.toDouble() ?? 0));
    return {
      'purchased': sum('buy', 'invested'),
      'worthReceived': sum('buy', 'worth'),
      'bonus': sum('buy', 'bonus'),
      'given': sum('sell', 'given'),
      'deducted': sum('sell', 'deducted'),
      'commission': sum('sell', 'commission'),
      'cashCollected': sum('sell', 'cashReceived'),
      'remaining': loadTotal(),
    };
  }

  /// Online Send / Withdraw / Deposit. ONLY the linked account moves.
  /// Returns the fee charged (0 for deposits).
  Future<double> recordOnlineTxn({
    required String account,
    required String kind, // 'send' | 'withdraw' | 'deposit'
    required double amount,
    String customer = '',
    String phone = '',
  }) async {
    if (amount <= 0) throw ArgumentError('Amount must be > 0.');
    final rates = Map<String, dynamic>.from(
      (money['onlineRates'] as Map?) ?? {'send': 10.0, 'withdraw': 20.0},
    );
    final rate = kind == 'withdraw'
        ? (rates['withdraw'] as num?)?.toDouble() ?? 20
        : (rates['send'] as num?)?.toDouble() ?? 10;
    final fee = kind == 'deposit' ? 0.0 : onlineFeeFor(amount, rate);
    final effects = onlineTxnEffects(kind: kind, amount: amount, fee: fee);
    await _setAccountBalance(
      account,
      onlineBalance(account) + effects.accountDelta,
    );
    await _setCash(cashBalance + effects.cashDelta);
    await add('etxns', {
      'provider': account,
      'type': kind,
      'amount': amount,
      'commission': fee,
      'customer': customer,
      'phone': phone,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    if (kind != 'deposit') {
      // Turnover = full amount, profit = fee only (same rule as v15).
      await createSale({
        'type': 'online',
        'desc': '$account ${kind == 'send' ? 'Send' : 'Withdraw'}',
        'customer': customer,
        'phone': phone,
        'amount': amount,
        'profit': fee,
        'payment': account,
        'date': Ui.todayKey(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      });
    }
    return fee;
  }

  /// Adds an online account in Settings (opening balance 0 by default).
  Future<void> addOnlineAccount(String name, {double opening = 0}) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    if (col('onlineAccounts').any((a) => (a['name'] as String?) == clean)) {
      return;
    }
    await add('onlineAccounts', {
      'name': clean,
      'opening': opening,
      'balance': opening,
      'date': Ui.todayKey(),
    });
  }

  /// Expense from a pocket: Cash (cash balance) or an online account.
  /// That pocket goes down by the amount; Total Money goes down too.
  Future<void> addExpensePocket({
    required String desc,
    required double amount,
    required String pocket,
    String category = 'General',
  }) async {
    if (amount <= 0) throw ArgumentError('Amount must be > 0.');
    if (pocket == 'Cash') {
      await _setCash(cashBalance - amount);
    } else if (isOnlinePocket(pocket) ||
        col('onlineAccounts').any((a) => (a['name'] as String?) == pocket)) {
      await _setAccountBalance(pocket, onlineBalance(pocket) - amount);
    }
    await add('expenses', {
      'desc': desc,
      'category': category,
      'amount': amount,
      'pocket': pocket,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ---------- Phase 4 — Printing: quick vs linked ----------

  /// Quick Print (small / unknown customer): type + pages + amount only,
  /// no name. Adds to the Printing total for the date.
  Future<void> quickPrint({
    required String type,
    required int pages,
    required double amount,
    required String source,
    required bool flatRate,
    String breakdown = '',
  }) async {
    await createSale({
      'type': 'printing',
      'desc': '$type × $pages',
      'customer': '',
      'phone': '',
      'amount': amount,
      'profit': amount,
      'qty': pages,
      'payment': 'Cash',
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await add('printing', {
      'ptype': type,
      'desc': '$type × $pages',
      'breakdown': breakdown,
      'source': source,
      'flatRate': flatRate,
      'pages': pages,
      'customer': '',
      'phone': '',
      'kind': 'small',
      'status': 'Done',
      'payment': 'Cash',
      'amount': amount,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await _setCash(cashBalance + amount);
  }

  /// Linked Print (big job): customer name + phone required, status
  /// Pending → Done. Payment Cash (cash up now) or Udhar (Balance Due up).
  Future<String> linkedPrint({
    required String type,
    required int pages,
    required double amount,
    required String source,
    required bool flatRate,
    required String customer,
    required String phone,
    String breakdown = '',
    String payment = 'Cash',
  }) async {
    final id = await add('printing', {
      'ptype': type,
      'desc': '$type × $pages',
      'breakdown': breakdown,
      'source': source,
      'flatRate': flatRate,
      'pages': pages,
      'customer': customer,
      'phone': phone,
      'kind': 'linked',
      'status': 'Pending',
      'payment': payment,
      'amount': amount,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await createSale({
      'type': 'printing',
      'desc': '$type × $pages — $customer',
      'customer': customer,
      'phone': phone,
      'amount': amount,
      'profit': amount,
      'qty': pages,
      'payment': payment,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    if (payment == 'Cash') {
      await _setCash(cashBalance + amount);
    } else {
      await saveCustomer(
        name: customer,
        phone: phone,
        balanceDelta: amount,
        spentDelta: amount,
        payment: 'Udhar',
      );
    }
    return id;
  }

  /// Marks a linked print job Done (WhatsApp "ready" message is built by
  /// the UI from [printReadyMessage]).
  Future<void> markPrintDone(String jobId) async {
    await update('printing', jobId, {'status': 'Done'});
  }

  // ---------- Phase 4 — Invoices (New Sale) ----------

  String nextInvoiceNumberForToday() {
    final today = Ui.todayKey();
    final todays = col('invoices')
        .where((i) => i['date'] == today)
        .map((i) => (i['number'] as String?) ?? '');
    return invoiceNumber(today, nextInvoiceSeq(todays, today));
  }

  /// Creates a mixed invoice: stock + printing + service lines in ONE
  /// invoice. Load and Online are NOT invoice lines (own screens).
  ///
  /// Effects on save: stock down per stock line; Cash / the picked online
  /// account up by Paid now; Balance Due up by (Total − Paid); service
  /// and linked-print lines create Pending to-dos. Returns the invoice
  /// number. Throws when paid > total.
  Future<String> createInvoice({
    required List<InvoiceLine> lines,
    required double paidNow,
    required String pocket, // Cash / Easypaisa / JazzCash / UBL / BoK / Udhar
    String customer = '',
    String phone = '',
    String address = '',
  }) async {
    if (lines.isEmpty) throw ArgumentError('Invoice has no lines.');
    final totals = invoiceTotals(lines, paidNow);
    if (paidNow > totals.total + 0.01) {
      throw ArgumentError('Paid now cannot be more than the total.');
    }
    final number = nextInvoiceNumberForToday();
    final date = Ui.todayKey();
    final now = DateTime.now().millisecondsSinceEpoch;
    await add('invoices', {
      'number': number,
      'customer': customer,
      'phone': phone,
      'address': address,
      'lines': lines
          .map(
            (l) => {
              'kind': l.kind,
              'name': l.name,
              'price': l.price,
              'qty': l.qty,
              'total': l.total,
            },
          )
          .toList(),
      'subtotal': totals.subtotal,
      'total': totals.total,
      'paid': paidNow,
      'due': totals.due,
      'pocket': pocket,
      'date': date,
      'ts': now,
    });
    for (final line in lines) {
      final tp = turnoverProfitFor(
        kind: line.kind,
        amount: line.total,
        buy: 0,
        sell: line.price,
        qty: line.qty,
      );
      await createSale({
        'type': line.kind,
        'desc': line.name,
        'customer': customer,
        'phone': phone,
        'amount': line.total,
        'profit': line.kind == 'product'
            ? tp.profit
            : line.total, // service/printing: whole fee is earning
        'qty': line.qty,
        'payment': pocket,
        'invoice': number,
        'date': date,
        'ts': now,
      });
      if (line.kind == 'product' && line.productId != null) {
        await adjustStock(line.productId!, -line.qty, sold: true);
      }
      if (line.kind == 'service' || line.kind == 'printing') {
        final orderId = await add('orders', {
          'service': line.name,
          'customer': customer,
          'phone': phone,
          'total': line.total,
          'advance': 0,
          'balance': line.total,
          'status': 'Pending',
          'payment': pocket,
          'date': date,
          'ts': now,
        });
        final order = col('orders').firstWhere((o) => o['id'] == orderId);
        await addTodoForOrder(order);
      }
    }
    if (paidNow > 0) {
      if (pocket == 'Cash') {
        await _setCash(cashBalance + paidNow);
      } else if (pocket != 'Udhar') {
        await _setAccountBalance(pocket, onlineBalance(pocket) + paidNow);
      }
    }
    if (customer.isNotEmpty) {
      await saveCustomer(
        name: customer,
        phone: phone,
        address: address,
        balanceDelta: totals.due,
        spentDelta: totals.total,
        payment: pocket,
      );
    }
    return number;
  }

  /// Pay Udhar (collect khata): Cash +amount, customer Balance Due
  /// −amount. Returns the new balance.
  Future<double> payUdhar(String customerId, double amount) async {
    if (amount <= 0) throw ArgumentError('Amount must be > 0.');
    final row = col('customers')
        .where((c) => c['id'] == customerId)
        .firstOrNull;
    if (row == null) throw ArgumentError('Customer not found.');
    final bal = (row['balance'] as num?)?.toDouble() ?? 0;
    final paid = amount.clamp(0, bal);
    await update('customers', customerId, {
      'balance': roundMoney(bal - paid),
      'lastPayment': 'Cash',
      'lastVisit': Ui.todayKey(),
    });
    await _setCash(cashBalance + paid);
    return roundMoney(bal - paid);
  }

  /// One-khata customer profile: spent split by category, ONE Balance Due
  /// total, last visit, pending jobs.
  Map<String, dynamic> customerProfile(String customerId) {
    final row = col('customers')
        .where((c) => c['id'] == customerId)
        .firstOrNull;
    if (row == null) return {};
    final name = (row['name'] as String?) ?? '';
    final phone = (row['phone'] as String?) ?? '';
    final spent = <String, double>{
      'Sales': 0,
      'Printing': 0,
      'Services': 0,
      'Load': 0,
      'Online': 0,
    };
    for (final s in col('sales')) {
      if ((s['customer'] as String?) != name &&
          (s['phone'] as String?) != phone) {
        continue;
      }
      final amt = (s['amount'] as num?)?.toDouble() ?? 0;
      switch (s['type']) {
        case 'product':
          spent['Sales'] = spent['Sales']! + amt;
        case 'printing':
          spent['Printing'] = spent['Printing']! + amt;
        case 'service':
          spent['Services'] = spent['Services']! + amt;
        case 'load':
          spent['Load'] = spent['Load']! + amt;
        case 'online':
          spent['Online'] = spent['Online']! + amt;
      }
    }
    final pending = col('orders')
        .where(
          (o) =>
              ((o['customer'] as String?) == name ||
                  (o['phone'] as String?) == phone) &&
              o['status'] != 'Completed',
        )
        .length;
    final pendingPrints = col('printing')
        .where(
          (p) =>
              ((p['customer'] as String?) == name ||
                  (p['phone'] as String?) == phone) &&
              p['status'] == 'Pending',
        )
        .length;
    return {
      'customer': row,
      'spent': spent,
      'totalSpent': spent.values.fold(0.0, (a, v) => a + v),
      'balanceDue': (row['balance'] as num?)?.toDouble() ?? 0,
      'lastVisit': row['lastVisit'] ?? '—',
      'pendingJobs': pending + pendingPrints,
    };
  }

  // ---------- Phase 4 — Reports + Cash Close ----------

  /// Category report for a date range, optionally filtered by customer
  /// name/phone and payment pocket. Categories: Sales, Printing, Services,
  /// Load, Online. Each: earned (profit), cash received, udhar given,
  /// commission/fee earned.
  Map<String, Map<String, double>> categoryReport({
    required String from,
    required String to,
    String customer = '',
    String payment = '',
  }) {
    final cats = {
      'Sales': <String, double>{
        'earned': 0,
        'cash': 0,
        'udhar': 0,
        'commission': 0,
      },
      'Printing': <String, double>{
        'earned': 0,
        'cash': 0,
        'udhar': 0,
        'commission': 0,
      },
      'Services': <String, double>{
        'earned': 0,
        'cash': 0,
        'udhar': 0,
        'commission': 0,
      },
      'Load': <String, double>{
        'earned': 0,
        'cash': 0,
        'udhar': 0,
        'commission': 0,
      },
      'Online': <String, double>{
        'earned': 0,
        'cash': 0,
        'udhar': 0,
        'commission': 0,
      },
    };
    String catFor(String type) => switch (type) {
      'product' => 'Sales',
      'printing' => 'Printing',
      'service' => 'Services',
      'load' => 'Load',
      'online' || 'recharge' => 'Online',
      _ => 'Sales',
    };
    for (final s in col('sales')) {
      final d = (s['date'] as String?) ?? '';
      if (d.compareTo(from) < 0 || d.compareTo(to) > 0) continue;
      if (customer.isNotEmpty) {
        final name = (s['customer'] as String?) ?? '';
        final ph = (s['phone'] as String?) ?? '';
        if (!name.toLowerCase().contains(customer.toLowerCase()) &&
            !ph.contains(customer)) {
          continue;
        }
      }
      final pay = (s['payment'] as String?) ?? '';
      if (payment.isNotEmpty && pay != payment) continue;
      final cat = catFor((s['type'] as String?) ?? '');
      final row = cats[cat]!;
      final amt = (s['amount'] as num?)?.toDouble() ?? 0;
      final profit = (s['profit'] as num?)?.toDouble() ?? 0;
      row['earned'] = row['earned']! + profit;
      if (pay == 'Udhar') {
        row['udhar'] = row['udhar']! + amt;
      } else {
        row['cash'] = row['cash']! + amt;
      }
      if (cat == 'Load' || cat == 'Online') {
        row['commission'] = row['commission']! + profit;
      }
    }
    return cats;
  }

  /// Cash Close for today, computed from live balances (Buy Load is
  /// already reflected in cash/load — it is NOT subtracted again).
  /// Saves a cashDays record and carries the closing cash as tomorrow's
  /// opening. Returns null when the day is already closed.
  Future<Map<String, dynamic>?> closeDay() async {
    final today = Ui.todayKey();
    if (col('cashDays').any((d) => d['date'] == today)) return null;
    final close = cashClose(
      cashStarted: cashOpening,
      closingCash: cashBalance,
      loadTotal: loadTotal(),
      onlineTotal: onlineTotal(),
      earnedToday: todayEarned(),
      expensesToday: todayExpenses(),
    );
    final load = loadDaySummary(today);
    final online = col('onlineAccounts')
        .map(
          (a) => {
            'name': a['name'],
            'started': (a['opening'] as num?)?.toDouble() ?? 0,
            'now': (a['balance'] as num?)?.toDouble() ?? 0,
          },
        )
        .toList();
    final record = {
      'id': today,
      'date': today,
      'opening': close.cashStarted,
      'income': close.earnedToday,
      'expenses': close.expensesToday,
      'closing': close.closingCash,
      'loadTotal': close.loadTotal,
      'onlineTotal': close.onlineTotal,
      'totalMoney': close.total,
      'profit': close.profit,
      'loadPurchased': load['purchased'],
      'loadGiven': load['given'],
      'loadDeducted': load['deducted'],
      'loadCommission': load['commission'],
      'loadRemaining': load['remaining'],
      'onlineAccounts': online,
      'locked': true,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await add('cashDays', record);
    // Carry closing cash as tomorrow's opening. Load / online balances
    // carry themselves — they are live balances, not daily figures.
    money['cashOpening'] = close.closingCash;
    await _saveProfileDoc();
    notifyListeners();
    return record;
  }

  // ---------- backup / restore ----------

  String exportJson() {
    final data = <String, dynamic>{
      'profile': profile,
      'services': services,
      'etRates': etRates,
      'printRates': printRates,
      'printRateCard': printRateCard.toMap(),
      'money': money,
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
    if (data['money'] is Map) {
      money = Map<String, dynamic>.from(data['money'] as Map);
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
