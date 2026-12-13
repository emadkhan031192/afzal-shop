import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/customers.dart';
import '../core/firebase_ready.dart';
import '../core/logic.dart';
import '../core/money.dart';
import '../core/theme.dart';

/// Collections stored under `users/{uid}/...` in Firestore.
/// In offline demo mode the same lists live only in memory on this device
/// (clearly labelled in the UI — nothing is faked as synced).
///
/// `moneyTxns` is the ONE money ledger. Every rupee that moves posts one
/// row there (see [_postLedger]); all balances are recomputed from it.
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
  // Single ledger money engine (v1.1.0): every money movement is one row.
  'moneyTxns',
];

/// Seed Services List: (name, category, price). The Printing entries are
/// the shop's real price list — Total = qty × rate, flat, no tiers.
/// Scanning lives in Online Services, NOT Printing.
const kSeedServices = [
  ('Videography', 'Videography', 0.0),
  ('Digital Marketing', 'Digital Marketing', 0.0),
  ('Social Media Designing', 'Design', 0.0),
  ('YouTube Thumbnail', 'Design', 0.0),
  ('CV Designing', 'Design', 0.0),
  ('Online Apply', 'Online Services', 0.0),
  ('4*6 Photo Printing', 'Printing', 80.0),
  ('Photocopy', 'Printing', 10.0),
  ('A4 Glossy photo', 'Printing', 180.0),
  ('Passport size photo', 'Printing', 150.0),
  ('B&W print L', 'Printing', 20.0),
  ('B&W print H', 'Printing', 10.0),
  ('B&W print M', 'Printing', 13.0),
  ('Color Printing L', 'Printing', 30.0),
  ('Color Printing M', 'Printing', 25.0),
  ('Scanning', 'Online Services', 20.0),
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

  /// v1.1.0+9: Firestore writes in flight right now. The pill shows
  /// "Saving…" while this is > 0 and "Synced" only after it drains.
  int _pendingWrites = 0;
  int get pendingWrites => _pendingWrites;

  SyncStatus get syncStatus => syncStatusFor(
    demo: demo,
    firebaseReady: firebaseReady,
    everSynced: _everSynced,
    lastSyncFailed: lastSyncFailed,
    pendingWrites: _pendingWrites,
  );

  /// Tap-to-retry from the sync pill: re-attempts a real Firestore read.
  /// Does nothing while offline/demo. Returns true when sync recovered.
  Future<bool> retrySync() async {
    if (!_online) return false;
    try {
      // Fix 3: a pending offline restore wins — push it BEFORE the
      // load, or the server snapshot would wipe the restored rows.
      if (restorePending) {
        final pushed = await _pushAllToFirestore().timeout(
          const Duration(seconds: 20),
          onTimeout: () => false,
        );
        profile['restorePending'] = !pushed;
        await _saveProfileDoc();
      }
      await _loadFromFirestore();
      // A re-applied snapshot can bring back stale rows; heal on the
      // spot so deleted/cleared data cannot reappear after a retry.
      await moneySelfHeal();
      _startListeners();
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
    'dashboardView': 'current',
    'fontFamily': 'Poppins',
  };
  Map<String, dynamic> etRates = {'send': 10.0, 'withdraw': 20.0};
  Map<String, dynamic> printRates = {for (final t in kPrintTypes) t: 0.0};

  String thankYouTemplate = 'classic';

  /// Phase 4 — Money Plan settings + live balances.
  ///
  /// SINGLE LEDGER: `moneyTxns` is the only truth. Balances are
  /// recomputed from [money] base openings + the ledger on every read
  /// (see [cashBalance], [loadBalance], [onlineBalance]); a stored value
  /// that disagrees is never read. Shape of [money]:
  /// {
  ///   'cashBase': 0.0,            // opening cash (edited in Settings)
  ///   'loadBase': {company: 0.0}, // opening load per company
  ///   'cashBalance': 0.0,         // MIRROR of the computed cash (never read)
  ///   'cashOpening': 0.0,         // MIRROR of today's derived opening
  ///   'loadBalances': {company: balance}, // MIRROR of computed load
  ///   'onlineRates': {'send': 10.0, 'withdraw': 20.0},
  ///   'commissionPacks': [{'company':'Zong','pack':250,'deduct':230}, ...],
  ///   'ledgerMigrated': false,    // legacy balances seeded into base once
  /// }
  /// Online account openings live on the 'onlineAccounts' rows
  /// ('opening' = base; 'balance' is a mirror, never read).
  Map<String, dynamic> money = {
    'cashBase': 0.0,
    'loadBase': <String, dynamic>{},
    'cashBalance': 0.0,
    'cashOpening': 0.0,
    'loadBalances': <String, dynamic>{},
    'onlineRates': {'send': 10.0, 'withdraw': 20.0},
    'commissionPacks': <Map<String, dynamic>>[],
    'ledgerMigrated': false,
  };

  /// Ids of deleted records, tombstoned so a Firestore snapshot can never
  /// resurrect them. Persisted in the profile doc under 'deletedIds'
  /// (capped at 2000, oldest dropped first).
  final Set<String> _deletedIds = {};

  /// Clear sequence: bumped by [clearAllShopData] and stamped on the
  /// profile doc ('clearSeq'). A snapshot whose clear sequence is older
  /// than this one is pre-clear data and is dropped wholesale by
  /// [applyRemoteSnapshot] — so a cleared shop can never come back from
  /// a stale server copy, even though the old tombstones may have been
  /// capped away.
  int _clearSeq = 0;
  int get clearSeq => _clearSeq;

  List<Map<String, dynamic>> col(String name) => _cols[name] ?? [];

  /// The money ledger: every money movement is one row here.
  List<Map<String, dynamic>> get moneyTxns => col('moneyTxns');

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
    var loadedOk = false;
    if (!_online) {
      // Demo mode, or Firebase never initialised (e.g. web appId on
      // Android): local data only, never touch Firestore.
      _seedLocal();
      loadedOk = true;
    } else {
      try {
        await _loadFromFirestore();
        _everSynced = true;
        lastSyncFailed = false;
        loadedOk = true;
      } catch (_) {
        // Offline: Firestore persistent cache serves reads; try once more.
        try {
          await _loadFromFirestore();
          _everSynced = true;
          lastSyncFailed = false;
          loadedOk = true;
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
    if (loadedOk) {
      // One-time migration: legacy stored balances become base openings.
      await _migrateLegacyBalances();
      // One-time migration: the single fee store (fix 4).
      _migrateFeeRatesOnce();
      // Prune orphans, backfill missing rows, recompute.
      await moneySelfHeal();
      // Fix 3: an offline restore wins on the next sign-in — push it
      // now, while the restored rows are still in memory.
      if (restorePending && _online) {
        final pushed = await _pushAllToFirestore().timeout(
          const Duration(seconds: 20),
          onTimeout: () => false,
        );
        profile['restorePending'] = !pushed;
        await _saveProfileDoc();
      }
      // Real printing price list (never duplicates, fixes Scanning).
      await ensurePrintingServices();
    }
    // v1.1.0+9: live listeners AFTER the heal, so the app converges
    // with the web without a restart (the old app only read Firestore
    // once, at startup — a sale on the web never reached it).
    if (_online) _startListeners();
    _refreshDerived();
    loading = false;
    notifyListeners();
  }

  /// Live Firestore listeners, one per collection + the profile doc.
  /// Snapshots carrying our own un-acked writes are skipped (the local
  /// cache already has them); everything else is applied through
  /// [applyRemoteSnapshot], so tombstones and clear sequences still
  /// guard against resurrection. Started once, after init's heal.
  final List<StreamSubscription<dynamic>> _listeners = [];
  StreamSubscription<dynamic>? _profileSub;

  void _startListeners() {
    if (!_online) return;
    _stopListeners();
    for (final c in kCollections) {
      final sub = _ref(c).snapshots().listen(
        (snap) {
          if (snap.metadata.hasPendingWrites) return;
          final rows = snap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
          applyRemoteSnapshot({c: rows});
          _refreshDerived();
          notifyListeners();
        },
        onError: (_) {
          lastSyncFailed = true;
          notifyListeners();
        },
      );
      _listeners.add(sub);
    }
    // Profile doc (money base, services, tombstones): the web rewrites
    // it on every money change, so a sale on the web must reach the
    // app's balances without a restart.
    _profileSub = _profileRef().snapshots().listen(
      (snap) {
        if (snap.metadata.hasPendingWrites) return;
        final d = snap.data();
        if (d == null) return;
        _applyProfileData(d);
        _refreshDerived();
        notifyListeners();
      },
      onError: (_) {
        lastSyncFailed = true;
        notifyListeners();
      },
    );
  }

  void _stopListeners() {
    for (final sub in _listeners) {
      sub.cancel();
    }
    _listeners.clear();
    _profileSub?.cancel();
    _profileSub = null;
  }

  @override
  void dispose() {
    _stopListeners();
    super.dispose();
  }

  /// Applies one profile document (money, services, rates, tombstones)
  /// to the local store. Shared by [_loadFromFirestore] and the live
  /// profile listener, so a change on the web reaches the app without a
  /// restart. Returns the server's clear sequence, if any.
  int? _applyProfileData(Map<String, dynamic> d) {
    int? serverClearSeq;
    if (d['profile'] is Map) {
      profile = Map<String, dynamic>.from(d['profile'] as Map);
      // UNION the server tombstones into the local set — never replace
      // it. The server profile may be stale (written by a store that
      // loaded before a delete), and replacing would wipe local
      // tombstones and let deleted docs resurrect on the next load.
      _deletedIds.addAll(
        ((profile['deletedIds'] as List?) ?? []).map((e) => e.toString()),
      );
      profile['deletedIds'] = _deletedIds.toList();
      serverClearSeq = (profile['clearSeq'] as num?)?.toInt() ?? 0;
      if (serverClearSeq > _clearSeq) {
        // Another device cleared the shop after our last load: adopt
        // the clear locally before applying the snapshot.
        _applyClearLocal(serverClearSeq);
      }
      _clearSeq = _clearSeq > serverClearSeq ? _clearSeq : serverClearSeq;
      profile['clearSeq'] = _clearSeq;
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
    if (d['money'] is Map) {
      money = Map<String, dynamic>.from(d['money'] as Map);
      // v1.1.0+9: a money object last written by the web carries
      // base.cash / base.load instead of cashBase / loadBase — adopt
      // them as the base so the two sides never disagree about
      // openings. (App-shaped money wins when both are present.)
      if (money['cashBase'] == null && money['base'] is Map) {
        final b = money['base'] as Map;
        money['cashBase'] = (b['cash'] as num?)?.toDouble() ?? 0;
        if (b['load'] is Map) {
          money['loadBase'] = Map<String, dynamic>.from(b['load'] as Map);
        }
      }
      money['loadBalances'] = Map<String, dynamic>.from(
        (money['loadBalances'] as Map?) ?? <String, dynamic>{},
      );
      money['loadBase'] = Map<String, dynamic>.from(
        (money['loadBase'] as Map?) ?? <String, dynamic>{},
      );
      money['onlineRates'] = Map<String, dynamic>.from(
        (money['onlineRates'] as Map?) ?? {'send': 10.0, 'withdraw': 20.0},
      );
    }
    if (d['thankYouTemplate'] is String) {
      thankYouTemplate = d['thankYouTemplate'] as String;
    }
    return serverClearSeq;
  }

  Future<void> _loadFromFirestore() async {
    final prof = await _profileRef().get();
    int? serverClearSeq;
    if (prof.exists && prof.data() != null) {
      serverClearSeq = _applyProfileData(prof.data()!);
    }
    final snapshot = <String, List<Map<String, dynamic>>>{};
    for (final c in kCollections) {
      final snap = await _ref(c).get();
      snapshot[c] = snap.docs
          .map((doc) => {'id': doc.id, ...doc.data()})
          .toList();
    }
    // Drops tombstoned ids and any pre-clear snapshot (see
    // [applyRemoteSnapshot]); never resurrects deleted/cleared data.
    applyRemoteSnapshot(snapshot, remoteClearSeq: serverClearSeq);
    _refreshDerived();
  }

  /// Applies a Firestore snapshot (one doc list per collection) to the
  /// local lists. This is the ONE place a snapshot may re-enter the
  /// store, so every resurrection guard lives here:
  /// * any doc whose id is tombstoned is dropped;
  /// * a snapshot whose clear sequence is older than [clearSeq] is
  ///   pre-clear data and is dropped wholesale;
  /// * a newer clear sequence wipes the local shop first.
  /// Only the collections present in [docs] are replaced.
  void applyRemoteSnapshot(
    Map<String, List<Map<String, dynamic>>> docs, {
    int? remoteClearSeq,
    Iterable<String>? deletedIds,
  }) {
    if (deletedIds != null) {
      _deletedIds.addAll(deletedIds.map((e) => e.toString()));
    }
    if (remoteClearSeq != null && remoteClearSeq < _clearSeq) return;
    if (remoteClearSeq != null && remoteClearSeq > _clearSeq) {
      _applyClearLocal(remoteClearSeq);
    }
    for (final entry in docs.entries) {
      if (!_cols.containsKey(entry.key)) continue;
      _cols[entry.key] = entry.value
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((row) => !_deletedIds.contains(row['id'] as String?))
          .toList();
    }
    _refreshDerived();
  }

  /// Wipes every local list and resets the money bases to zero, adopting
  /// clear sequence [seq]. The built-in Services List (the Printing price
  /// list) is kept — wiping it would leave Quick Sale / invoices with
  /// nothing to pick until the user re-adds every price by hand.
  void _applyClearLocal(int seq) {
    for (final c in kCollections) {
      _cols[c]!.clear();
    }
    money = {
      'cashBase': 0.0,
      'loadBase': <String, dynamic>{},
      'cashBalance': 0.0,
      'cashOpening': 0.0,
      'loadBalances': <String, dynamic>{},
      'onlineRates': {'send': 10.0, 'withdraw': 20.0},
      'commissionPacks': <Map<String, dynamic>>[],
      'ledgerMigrated': true,
      'clearSeq': seq,
    };
    // Fix 8: a clear resets the fee rates and printing rates too, so a
    // fresh shop never inherits a stale rate.
    etRates = {'send': 10.0, 'withdraw': 20.0};
    printRates = {for (final t in kPrintTypes) t: 0.0};
    profile['monthlyShopExpenses'] = [];
    _clearSeq = seq;
    profile['clearSeq'] = seq;
    _refreshDerived();
  }

  /// Clear All: wipes the whole shop — every local list, every Firestore
  /// document in every collection, all money bases back to Rs 0 — and
  /// tombstones every id it removes plus a new clear sequence, so no
  /// snapshot taken before the clear can ever bring the data back. The
  /// four default online accounts are re-created empty (opening Rs 0)
  /// and the built-in Services List is kept (see [_applyClearLocal]).
  /// Returns true only after the server wipe lands (fix 8) — when
  /// online and the wipe fails, local data is left untouched and false
  /// is returned, so nothing is lost silently. Offline, the local wipe
  /// still happens and the clear sequence + tombstones sync later.
  Future<bool> clearAllShopData() async {
    final idsByColl = <String, List<String>>{};
    final allIds = <String>{};
    for (final c in kCollections) {
      final ids = col(c)
          .map((r) => (r['id'] as String?) ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      idsByColl[c] = ids;
      allIds.addAll(ids);
    }
    for (final s in services) {
      final id = (s['id'] as String?) ?? '';
      if (id.isNotEmpty) allIds.add(id);
    }
    if (_online) {
      try {
        for (final entry in idsByColl.entries) {
          await _deleteCollectionBatch(entry.key, entry.value).timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              throw TimeoutException('Clear All server wipe timed out');
            },
          );
        }
      } catch (_) {
        lastSyncFailed = true;
        return false;
      }
    }
    _tombstone(allIds);
    _clearSeq++;
    profile['clearSeq'] = _clearSeq;
    _applyClearLocal(_clearSeq);
    for (final name in kDefaultOnlineAccounts) {
      await add('onlineAccounts', {
        'name': name,
        'opening': 0.0,
        'balance': 0.0,
        'date': Ui.todayKey(),
      });
    }
    _refreshDerived();
    await _saveProfileDoc();
    notifyListeners();
    return true;
  }

  Future<void> _saveProfileDoc() async {
    if (!_online) return;
    // Always write the CURRENT tombstones + clear sequence: a store
    // that loaded before a delete/clear must never overwrite them with
    // a stale profile that lacks them.
    profile['deletedIds'] = _deletedIds.toList();
    profile['clearSeq'] = _clearSeq;
    await _trackedWrite(
      () => _profileRef().set({
        'profile': profile,
        'services': services,
        'etRates': etRates,
        'printRates': printRates,
        'money': money,
        'thankYouTemplate': thankYouTemplate,
      }, SetOptions(merge: true)),
    );
  }

  Future<void> saveProfile() async {
    await _saveProfileDoc();
    notifyListeners();
  }

  Future<void> _seedFirestore() async {
    services = [
      for (final (name, cat, price) in kSeedServices)
        {'id': newId('sv'), 'name': name, 'cat': cat, 'price': price},
    ];
    await _saveProfileDoc();
    seeded = true;
  }

  void _seedLocal() {
    services = [
      for (final (name, cat, price) in kSeedServices)
        {'id': newId('sv'), 'name': name, 'cat': cat, 'price': price},
    ];
    seeded = true;
  }

  // ---------- generic CRUD ----------

  Future<String> add(String coll, Map<String, dynamic> data) async {
    final id = data['id'] as String? ?? newId(coll);
    // A tombstoned id must never come back — not from a snapshot, a
    // restore, or a stale in-memory copy. Fresh ids never collide with
    // tombstones, so legit creates are unaffected.
    if (_deletedIds.contains(id)) return id;
    final row = {'id': id, ...data};
    _cols[coll]!.add(row);
    notifyListeners();
    if (_online) {
      _pendingWrites++;
      notifyListeners();
      try {
        await _ref(coll).doc(id).set(_firestoreSafe(row));
        _everSynced = true;
      } catch (_) {
        // Queued by the persistent cache; local list already updated.
        lastSyncFailed = true;
      } finally {
        _pendingWrites--;
        notifyListeners();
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
      _pendingWrites++;
      notifyListeners();
      try {
        await _ref(coll).doc(id).update(_firestoreSafe(patch));
        _everSynced = true;
      } catch (_) {
        lastSyncFailed = true;
      } finally {
        _pendingWrites--;
        notifyListeners();
      }
    }
  }

  Future<void> remove(String coll, String id) async {
    _cols[coll]!.removeWhere((e) => e['id'] == id);
    notifyListeners();
    if (_online) {
      _pendingWrites++;
      notifyListeners();
      try {
        await _ref(coll).doc(id).delete();
        _everSynced = true;
      } catch (_) {
        lastSyncFailed = true;
      } finally {
        _pendingWrites--;
        notifyListeners();
      }
    }
  }

  /// Runs one Firestore write while the "Saving…" pill is up. Local
  /// lists are already updated by the caller — this only tracks the
  /// in-flight write so the pill is honest about it.
  Future<void> _trackedWrite(Future<void> Function() write) async {
    if (!_online) return;
    _pendingWrites++;
    notifyListeners();
    try {
      await write();
      _everSynced = true;
    } catch (_) {
      lastSyncFailed = true;
    } finally {
      _pendingWrites--;
      notifyListeners();
    }
  }

  /// Pushes a whole collection to Firestore in ONE batched commit per
  /// chunk (fix 10b: one WriteBatch per collection push instead of N
  /// sequential setDoc awaits; Firestore caps a batch at 500 ops, so
  /// chunks are 450). Throws on failure — the caller decides what
  /// "success" means. Does nothing offline.
  Future<void> _pushCollectionBatch(
    String coll,
    List<Map<String, dynamic>> rows,
  ) async {
    if (!_online) return;
    const chunk = 450;
    for (var start = 0; start < rows.length; start += chunk) {
      final batch = _db.batch();
      for (final row in rows.skip(start).take(chunk)) {
        final id = row['id'] as String? ?? newId(coll);
        batch.set(_ref(coll).doc(id), _firestoreSafe(row));
      }
      _pendingWrites++;
      notifyListeners();
      try {
        await batch.commit();
        _everSynced = true;
      } finally {
        _pendingWrites--;
        notifyListeners();
      }
    }
  }

  /// Deletes a whole set of docs from Firestore in batched commits
  /// (same 450-op chunks as [_pushCollectionBatch]). Throws on failure.
  Future<void> _deleteCollectionBatch(String coll, List<String> ids) async {
    if (!_online) return;
    const chunk = 450;
    for (var start = 0; start < ids.length; start += chunk) {
      final batch = _db.batch();
      for (final id in ids.skip(start).take(chunk)) {
        batch.delete(_ref(coll).doc(id));
      }
      _pendingWrites++;
      notifyListeners();
      try {
        await batch.commit();
        _everSynced = true;
      } finally {
        _pendingWrites--;
        notifyListeners();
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
      await _trackedWrite(
        () => _ref('stock').doc(productId).update({
          'qty': FieldValue.increment(delta),
          if (sold) 'lastSoldAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    }
  }

  // ---------- permanent customers (Phase 3) ----------

  /// Search permanent customers by name or phone (from 2 letters).
  List<Map<String, dynamic>> findCustomers(String query) =>
      searchCustomers(col('customers'), query);

  /// Price Check lookup (v1.1.0+10): finds the stock row for a scanned
  /// code or a typed code/name. Exact code match first, then exact
  /// name, then a single name-contains hit — otherwise null ("Not
  /// found"). Reads the local store only, so it works offline; an empty
  /// store simply finds nothing. The UI shows ONLY the row's name +
  /// selling price — never buy price, stock qty or totals.
  Map<String, dynamic>? findProductForPriceCheck(String query) {
    final q = query.trim();
    if (q.isEmpty) return null;
    final upper = q.toUpperCase();
    for (final p in col('stock')) {
      if (((p['code'] as String?) ?? '').trim().toUpperCase() == upper) {
        return p;
      }
    }
    for (final p in col('stock')) {
      if (((p['name'] as String?) ?? '').trim().toLowerCase() ==
          q.toLowerCase()) {
        return p;
      }
    }
    final hits = col('stock')
        .where(
          (p) => ((p['name'] as String?) ?? '').toLowerCase().contains(
            q.toLowerCase(),
          ),
        )
        .toList();
    return hits.length == 1 ? hits.first : null;
  }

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

  /// Reverses a customer's Balance Due / Total Spent by the given amounts
  /// (used when an invoice / Udhar print job is deleted). Does nothing
  /// when no such customer exists — a reversal never creates a ghost
  /// customer with a negative balance.
  Future<void> _reverseCustomer(
    String? name,
    String? phone,
    double balanceDelta,
    double spentDelta,
  ) async {
    final n = (name ?? '').trim();
    if (n.isEmpty) return;
    final target = findMergeTarget(col('customers'), {
      'name': n,
      'phone': (phone ?? '').trim(),
    });
    if (target == null) return;
    await saveCustomer(
      name: n,
      phone: (phone ?? '').trim(),
      balanceDelta: -balanceDelta,
      spentDelta: -spentDelta,
    );
  }

  // ---------- sales / orders ----------

  /// Adds a sale record WITHOUT posting money. Internal flows use this
  /// and post their own ledger row ([_postLedger]); the public
  /// [createSale] posts the ledger row for the sale itself.
  Future<String> _addSaleRecord(Map<String, dynamic> sale) =>
      add('sales', sale);

  /// Creates a sale unless one already exists for [orderId]
  /// (duplicate-sale guard). Posts its ledger row, so a standalone sale
  /// (Quick Sale, direct sale) moves money exactly once. Returns the sale
  /// id, or null if blocked. [idempotencyKey] guards a double-tap on
  /// Save (fix 6): the second call returns the first sale's id without
  /// posting again.
  Future<String?> createSale(
    Map<String, dynamic> sale, {
    String? idempotencyKey,
  }) async {
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      final existing = _saleSaveKeys[idempotencyKey];
      if (existing != null) return existing;
    }
    final orderId = sale['orderId'] as String? ?? '';
    if (!canCreateSaleForOrder(
      orderId,
      col('sales').map((s) => (s['orderId'] as String?) ?? ''),
    )) {
      return null;
    }
    final id = await _addSaleRecord(sale);
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      // Recorded before the ledger post below, so a second tap in the
      // same frame returns this id instead of posting twice.
      _saleSaveKeys[idempotencyKey] = id;
    }
    try {
      await _postLedgerForSale({...sale, 'id': id});
    } catch (e) {
      if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
        _saleSaveKeys.remove(idempotencyKey);
      }
      rethrow;
    }
    return id;
  }

  /// Marks an order Completed. Creates the linked sale exactly once
  /// (guarded), posts the completion ledger row even when the remainder
  /// to collect is Rs 0 (amount = collect, profit = full total — or 0
  /// when the order came from an invoice, where the profit was already
  /// posted at invoice time), marks any linked to-do done, and returns
  /// the sale id (or the existing one) so the UI can show the Thank You
  /// card.
  Future<String?> completeOrder(String orderId) async {
    final orders = col('orders');
    final i = orders.indexWhere((e) => e['id'] == orderId);
    if (i < 0) return null;
    final order = orders[i];
    final total = (order['total'] as num?)?.toDouble() ?? 0;
    final advance = (order['advance'] as num?)?.toDouble() ?? 0;
    final collect = roundMoney((total - advance).clamp(0, double.infinity));
    final fromInvoice = ((order['invoiceNo'] as String?) ?? '').isNotEmpty;
    final now = DateTime.now().millisecondsSinceEpoch;
    String? saleId;
    final existing = col('sales')
        .where((s) => s['orderId'] == orderId)
        .firstOrNull;
    if (existing != null) {
      saleId = existing['id'] as String;
    } else {
      saleId = await _addSaleRecord({
        'orderId': orderId,
        'type': 'service',
        'desc': order['service'] ?? order['jobName'] ?? 'Service order',
        'customer': order['customer'] ?? '',
        'phone': order['phone'] ?? '',
        'amount': collect,
        'profit': fromInvoice ? 0 : total,
        'payment': order['payment'] ?? 'Cash',
        'date': Ui.todayKey(),
        'ts': now,
      });
      final pocket = (order['payment'] as String?) ?? 'Cash';
      final isCash = pocket == 'Cash';
      await _postLedger(
        kind: 'service',
        cat: 'services',
        cashDelta: isCash ? collect : 0,
        accountDelta: isCash ? const {} : {pocket: collect},
        profitDelta: fromInvoice ? 0 : total,
        amount: collect,
        account: isCash ? '' : pocket,
        pocket: pocket,
        ref: 'SL-$saleId',
        recordId: saleId,
        customer: (order['customer'] as String?) ?? '',
        phone: (order['phone'] as String?) ?? '',
        desc: 'Order $orderId completed — remainder collected',
      );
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
      'invoiceNo': order['invoiceNo'] ?? '',
      'phone': order['phone'] ?? '',
    });
    if ((order['id'] as String?)?.isNotEmpty == true) {
      await update('orders', order['id'] as String, {'todoId': id});
    }
    return id;
  }

  // ---------- derived figures ----------

  List<Map<String, dynamic>> salesOn(String date) =>
      col('sales').where((s) => s['date'] == date).toList();

  List<Map<String, dynamic>> salesInMonth(String month) =>
      col('sales')
          .where((s) => (s['date'] as String? ?? '').startsWith(month))
          .toList();

  /// Today revenue — real sales only (see [revenueOn]).
  double todayRevenue() => revenueOn(Ui.todayKey());

  /// Month revenue — real sales only, from the ledger.
  double monthRevenue() => roundMoney(
    moneyTxns
        .where((t) => (t['date'] as String? ?? '').startsWith(Ui.monthKey()))
        .where(_countsAsRevenue)
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  /// Month profit from the ledger: every profit leg in the month.
  double monthProfit() => roundMoney(
    moneyTxns
        .where((t) => (t['date'] as String? ?? '').startsWith(Ui.monthKey()))
        .fold(0.0, (a, t) => a + _txnProfit(t)),
  );

  /// Ledger kinds that count as Turnover — money moved, not sales
  /// (web v16.1e fix 9): Load + Online + Cash In.
  static const kTurnoverKinds = {
    'load_buy',
    'load_sell',
    'online_send',
    'online_withdraw',
    'online_deposit',
    'cash_in',
  };

  /// True when a ledger row counts towards turnover on its date.
  static bool _countsAsTurnover(Map<String, dynamic> row) =>
      kTurnoverKinds.contains((row['kind'] as String?) ?? '');

  /// Turnover on one date: Load + Online + Cash In moved (ledger
  /// amounts). A Buy Load counts at its invested amount; only its
  /// bonus counts as Earned.
  double turnoverOn(String date) => roundMoney(
    moneyTxns
        .where((t) => t['date'] == date)
        .where(_countsAsTurnover)
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  /// Turnover in a month ('yyyy-MM').
  double turnoverInMonth(String month) => roundMoney(
    moneyTxns
        .where((t) => (t['date'] as String? ?? '').startsWith(month))
        .where(_countsAsTurnover)
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  /// Revenue in a date range (inclusive, 'yyyy-MM-dd') — real sales
  /// only, from the ledger (web v16.1e fix 9).
  double revenueInRange(String from, String to) => roundMoney(
    moneyTxns
        .where((t) {
          final d = (t['date'] as String?) ?? '';
          return d.compareTo(from) >= 0 && d.compareTo(to) <= 0;
        })
        .where(_countsAsRevenue)
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  /// Turnover in a date range (inclusive) — Load + Online + Cash In
  /// moved, from the ledger (web v16.1e fix 9).
  double turnoverInRange(String from, String to) => roundMoney(
    moneyTxns
        .where((t) {
          final d = (t['date'] as String?) ?? '';
          return d.compareTo(from) >= 0 && d.compareTo(to) <= 0;
        })
        .where(_countsAsTurnover)
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  /// Month turnover from the ledger (Load + Online + Cash In moved).
  double monthTurnover() => turnoverInMonth(Ui.monthKey());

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

  /// Revenue per day for the last 7 days (oldest first), PKT dates.
  List<({String label, double amount})> last7DaysRevenue() {
    final out = <({String label, double amount})>[];
    final now = Ui.nowPk();
    for (var d = 6; d >= 0; d--) {
      final day = now.subtract(Duration(days: d));
      final key =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      out.add((label: '${day.day}/${day.month}', amount: revenueOn(key)));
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

  // ---------- Single ledger money engine ----------

  static double _num(Map<String, dynamic> row, String key) =>
      (row[key] as num?)?.toDouble() ?? 0;

  /// A ledger row's per-company / per-account delta map, as doubles.
  static Map<String, double> _deltaMap(dynamic raw) {
    if (raw is! Map) return {};
    final out = <String, double>{};
    raw.forEach((k, v) {
      if (v is num) out[k.toString()] = v.toDouble();
    });
    return out;
  }

  // v1.1.0+9 — ONE ledger, TWO shapes. The web writes legs as
  // {cash, load, acct, profit}; the app writes {cashDelta, loadDelta,
  // accountDelta, profitDelta}. Every reader goes through these so both
  // sides count both shapes exactly once (a dual-written row carries
  // identical values in both; the native field wins, never sum both).
  // This is what closed the Rs 2,600 web-vs-app Cash gap (13-Dec-2026):
  // the app was blind to web-shaped rows while both pills said Synced.
  static double _txnCash(Map<String, dynamic> t) => t['cashDelta'] is num
      ? (t['cashDelta'] as num).toDouble()
      : _num(t, 'cash');
  static double _txnProfit(Map<String, dynamic> t) => t['profitDelta'] is num
      ? (t['profitDelta'] as num).toDouble()
      : _num(t, 'profit');
  static Map<String, double> _txnLoadBy(Map<String, dynamic> t) {
    final d = _deltaMap(t['loadDelta']);
    if (d.isNotEmpty) return d;
    final company = (t['company'] as String?) ?? '';
    final v = _num(t, 'load');
    return (company.isNotEmpty && v != 0) ? {company: v} : {};
  }

  static Map<String, double> _txnAcctBy(Map<String, dynamic> t) {
    final d = _deltaMap(t['accountDelta']);
    if (d.isNotEmpty) return d;
    final account = (t['account'] as String?) ?? '';
    final v = _num(t, 'acct');
    return (account.isNotEmpty && v != 0) ? {account: v} : {};
  }

  /// Cash base (opening cash, edited in Settings — base only, no ledger
  /// row, so it can never double-count).
  double get cashBase => _num(money, 'cashBase');

  /// Opening load for one company.
  double loadBase(String company) =>
      _num(_deltaMap(money['loadBase']), company);

  /// Opening balance of one online account (the row's 'opening' is base).
  double _onlineOpening(String name) {
    final row = col('onlineAccounts')
        .where((a) => (a['name'] as String?) == name)
        .firstOrNull;
    return (row?['opening'] as num?)?.toDouble() ?? 0;
  }

  double _ledgerCashSum([String? date]) => moneyTxns
      .where((t) => date == null || t['date'] == date)
      .fold(0.0, (a, t) => a + _txnCash(t));

  double _ledgerLoadSum(String company, [String? date]) => moneyTxns
      .where((t) => date == null || t['date'] == date)
      .fold(0.0, (a, t) => a + (_txnLoadBy(t)[company] ?? 0));

  double _ledgerAccountSum(String name, [String? date]) => moneyTxns
      .where((t) => date == null || t['date'] == date)
      .fold(0.0, (a, t) => a + (_txnAcctBy(t)[name] ?? 0));

  double _ledgerProfitSum([String? date]) => moneyTxns
      .where((t) => date == null || t['date'] == date)
      .fold(0.0, (a, t) => a + _txnProfit(t));

  /// Cash in Shop = base + every ledger cash leg. The ledger wins over
  /// any stored balance.
  double get cashBalance => roundMoney(cashBase + _ledgerCashSum());

  /// Today's derived opening cash: base + every ledger row dated BEFORE
  /// today. Never trusted from a stored snapshot.
  double get cashOpening {
    final open = dayOpening(Ui.todayKey());
    return (open['cash'] as num).toDouble();
  }

  /// All load companies known anywhere (defaults + base + ledger).
  Iterable<String> get _loadCompanies {
    final out = <String>{...kLoadCompanies};
    out.addAll(_deltaMap(money['loadBase']).keys);
    for (final t in moneyTxns) {
      out.addAll(_txnLoadBy(t).keys);
    }
    return out;
  }

  double loadBalance(String company) =>
      roundMoney(loadBase(company) + _ledgerLoadSum(company));

  double loadTotal() =>
      roundMoney(_loadCompanies.fold(0.0, (a, c) => a + loadBalance(c)));

  double onlineBalance(String name) =>
      roundMoney(_onlineOpening(name) + _ledgerAccountSum(name));

  double onlineTotal() => roundMoney(
    col('onlineAccounts')
        .fold(0.0, (a, e) => a + onlineBalance((e['name'] as String?) ?? '')),
  );

  double totalMoneyNow() => totalMoney(
    cash: cashBalance,
    loadTotal: loadTotal(),
    onlineTotal: onlineTotal(),
  );

  /// Derived opening for [date]: base + every ledger row dated before it.
  /// Cash Close starts from this — never from a stored snapshot.
  Map<String, dynamic> dayOpening(String date) {
    var cash = cashBase;
    final load = <String, double>{
      for (final c in _loadCompanies) c: loadBase(c),
    };
    final accounts = <String, double>{
      for (final a in col('onlineAccounts'))
        (a['name'] as String? ?? ''): _onlineOpening(
          (a['name'] as String?) ?? '',
        ),
    };
    for (final t in moneyTxns) {
      if ((t['date'] as String? ?? '').compareTo(date) >= 0) continue;
      cash += _txnCash(t);
      _txnLoadBy(t).forEach((k, v) => load[k] = (load[k] ?? 0) + v);
      _txnAcctBy(t).forEach((k, v) => accounts[k] = (accounts[k] ?? 0) + v);
    }
    return {
      'date': date,
      'cash': roundMoney(cash),
      'load': {for (final e in load.entries) e.key: roundMoney(e.value)},
      'accounts': {
        for (final e in accounts.entries) e.key: roundMoney(e.value),
      },
    };
  }

  /// Refreshes the stored mirrors (money['cashBalance'] /
  /// money['loadBalances'] / online row 'balance' / money['cashOpening'])
  /// from the ledger. The mirrors are never read — they exist so a stored
  /// value never disagrees with the ledger for long.
  void _refreshDerived() {
    money['cashBalance'] = cashBalance;
    money['cashOpening'] = cashOpening;
    money['loadBalances'] = {for (final c in _loadCompanies) c: loadBalance(c)};
    for (final row in col('onlineAccounts')) {
      row['balance'] = onlineBalance((row['name'] as String?) ?? '');
    }
    // v1.1.0+9: web-shaped base mirror — the web reads money['base']
    // (cash / load / accounts) as its openings, so both sides agree on
    // the base even when only one side wrote it last.
    money['base'] = {
      'cash': cashBase,
      'load': {for (final c in _loadCompanies) c: loadBase(c)},
      'accounts': {
        for (final a in col('onlineAccounts'))
          ((a['name'] as String?) ?? ''): _onlineOpening(
            (a['name'] as String?) ?? '',
          ),
      },
    };
  }

  /// After any money change: recompute mirrors, save the profile doc,
  /// notify.
  Future<void> _afterMoneyChange() async {
    _refreshDerived();
    notifyListeners();
    await _saveProfileDoc();
  }

  /// Posts ONE ledger row for a money movement. Shape:
  /// {id, kind, cat, date, ts, cashDelta, loadDelta:{company:amt},
  /// accountDelta:{name:amt}, profitDelta, amount, udhar, ref, recordId,
  /// invoiceNo, company, account, pocket, customer, phone, desc}.
  /// Kinds: sale | print | service | load_buy | load_sell | online_send |
  /// online_withdraw | online_deposit | expense | udhar_pay | cash_in |
  /// opening (legacy rows only — never posted by new code).
  Future<Map<String, dynamic>> _postLedger({
    required String kind,
    required String cat,
    String date = '',
    double cashDelta = 0,
    Map<String, double> loadDelta = const {},
    Map<String, double> accountDelta = const {},
    double profitDelta = 0,
    double amount = 0,
    double udhar = 0,
    String ref = '',
    String recordId = '',
    String invoiceNo = '',
    String company = '',
    String account = '',
    String pocket = 'Cash',
    String customer = '',
    String phone = '',
    String desc = '',
  }) async {
    final row = <String, dynamic>{
      'id': newId('txn'),
      'kind': kind,
      'cat': cat,
      'date': date.isEmpty ? Ui.todayKey() : date,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'cashDelta': roundMoney(cashDelta),
      'loadDelta': {
        for (final e in loadDelta.entries) e.key: roundMoney(e.value),
      },
      'accountDelta': {
        for (final e in accountDelta.entries) e.key: roundMoney(e.value),
      },
      'profitDelta': roundMoney(profitDelta),
      // v1.1.0+9 dual-write: the web reads cash/load/acct/profit, so
      // every new row carries both shapes with identical values
      // (readers prefer their native field, never sum both).
      'cash': roundMoney(cashDelta),
      'load': roundMoney(loadDelta.values.fold(0.0, (a, v) => a + v)),
      'acct': roundMoney(accountDelta.values.fold(0.0, (a, v) => a + v)),
      'profit': roundMoney(profitDelta),
      'amount': roundMoney(amount),
      'udhar': roundMoney(udhar),
      'ref': ref,
      'recordId': recordId,
      'invoiceNo': invoiceNo,
      'company': company,
      'account': account,
      'pocket': pocket,
      'customer': customer,
      'phone': phone,
      'desc': desc,
    };
    await add('moneyTxns', row);
    await _afterMoneyChange();
    return row;
  }

  /// Posts the ledger row for one standalone sale record (the public
  /// [createSale] path and the self-heal backfill). Internal flows that
  /// post their own row (invoice groups, load, online, print, completion)
  /// do NOT use this.
  Future<void> _postLedgerForSale(Map<String, dynamic> sale) async {
    final id = sale['id'] as String? ?? '';
    final type = (sale['type'] as String?) ?? '';
    final amount = _num(sale, 'amount');
    final profit = _num(sale, 'profit');
    final payment = (sale['payment'] as String?) ?? 'Cash';
    final date = (sale['date'] as String?) ?? Ui.todayKey();
    final customer = (sale['customer'] as String?) ?? '';
    final phone = (sale['phone'] as String?) ?? '';
    final desc = (sale['desc'] as String?) ?? '';
    final isCash = payment == 'Cash';
    final isOnline =
        !isCash &&
        payment != 'Udhar' &&
        (isOnlinePocket(payment) ||
            col('onlineAccounts')
                .any((a) => (a['name'] as String?) == payment));
    if (type == 'online') {
      final name = (sale['desc'] as String?) ?? '';
      final isWithdraw = name.toLowerCase().contains('withdraw');
      var provider = name.split(' ').first;
      if (!col('onlineAccounts')
          .any((a) => (a['name'] as String?) == provider)) {
        provider = isOnline ? payment : 'Easypaisa';
      }
      final fx = onlineTxnEffects(
        kind: isWithdraw ? 'withdraw' : 'send',
        amount: amount,
        fee: profit,
      );
      await _postLedger(
        kind: isWithdraw ? 'online_withdraw' : 'online_send',
        cat: 'online',
        date: date,
        cashDelta: fx.cashDelta,
        accountDelta: {provider: fx.accountDelta},
        profitDelta: fx.profitDelta,
        amount: amount,
        account: provider,
        pocket: provider,
        ref: 'SL-$id',
        recordId: id,
        customer: customer,
        phone: phone,
        desc: desc,
      );
      return;
    }
    if (type == 'load' || type == 'recharge') {
      final network =
          (sale['network'] as String?) ??
          (sale['company'] as String?) ??
          desc.split(' ').first;
      final deducted = roundMoney(amount - profit);
      await _postLedger(
        kind: 'load_sell',
        cat: 'load',
        date: date,
        cashDelta: isCash ? amount : 0,
        accountDelta: isCash || !isOnline ? const {} : {payment: amount},
        loadDelta: network.isEmpty ? const {} : {network: -deducted},
        profitDelta: profit,
        amount: amount,
        udhar: isCash || isOnline ? 0 : amount,
        company: network,
        pocket: payment,
        ref: 'SL-$id',
        recordId: id,
        customer: customer,
        phone: phone,
        desc: desc,
      );
      return;
    }
    final cat = switch (type) {
      'product' => 'sales',
      'service' => 'services',
      'printing' => 'printing',
      'cash_in' => 'cash_in',
      _ => 'sales',
    };
    final kind = switch (type) {
      'printing' => 'print',
      'cash_in' => 'cash_in',
      _ => 'sale',
    };
    await _postLedger(
      kind: kind,
      cat: cat,
      date: date,
      cashDelta: isCash ? amount : 0,
      accountDelta: isOnline ? {payment: amount} : const {},
      profitDelta: profit,
      amount: amount,
      udhar: payment == 'Udhar' ? amount : 0,
      pocket: payment,
      ref: id.startsWith('CI-') ? id : 'SL-$id',
      recordId: id,
      customer: customer,
      phone: phone,
      desc: desc,
    );
  }

  /// True when a ledger row counts towards Revenue (real sales only:
  /// product / service / printing / custom — see [revenueOn]).
  /// Load sells, online transfers and Cash In are money moved, not
  /// sales — they count in Turnover ([turnoverOn]), never in Revenue
  /// (web v16.1e fix 9). A completion row for an invoice-born order is
  /// skipped: the invoice row already counted the full charge, so
  /// counting the remainder again would double-count Total Spent.
  bool _countsAsRevenue(Map<String, dynamic> row) {
    final kind = (row['kind'] as String?) ?? '';
    if (kind == 'sale' || kind == 'print') {
      return true;
    }
    if (kind == 'service') {
      final saleId = (row['recordId'] as String?) ?? '';
      final sale = col('sales').where((s) => s['id'] == saleId).firstOrNull;
      final orderId = (sale?['orderId'] as String?) ?? '';
      if (orderId.isEmpty) return true;
      final order = col('orders').where((o) => o['id'] == orderId).firstOrNull;
      return ((order?['invoiceNo'] as String?) ?? '').isEmpty;
    }
    return false;
  }

  /// Today's earned = sum of today's ledger profit legs (load bonus,
  /// load commission, online fee, service/printing fees, Cash In, sale
  /// margins — every view counts each earning once).
  double todayEarned() => earnedOn(Ui.todayKey());

  /// Expenses on one date, from the ledger.
  double expensesOn(String date) => roundMoney(
    moneyTxns
        .where((t) => t['date'] == date && t['kind'] == 'expense')
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  double todayExpenses() => expensesOn(Ui.todayKey());

  double todayProfit() =>
      profitToday(earnedToday: todayEarned(), expensesToday: todayExpenses());

  // ---------- Phase 4.1 — by-date figures (date filter bars) ----------
  // Balances (cash / load / online) are LIVE and stay live — only the
  // dated figures below move when the user picks a previous date.

  /// Rows of [coll] whose 'date' is exactly [date].
  List<Map<String, dynamic>> rowsOn(String coll, String date) =>
      col(coll).where((r) => r['date'] == date).toList();

  /// Revenue (turnover) on one date, from the ledger.
  double revenueOn(String date) => roundMoney(
    moneyTxns
        .where((t) => t['date'] == date)
        .where(_countsAsRevenue)
        .fold(0.0, (a, t) => a + _num(t, 'amount')),
  );

  /// Earned (profit) on one date, from the ledger.
  double earnedOn(String date) => roundMoney(_ledgerProfitSum(date));

  /// Profit (earned − expenses) on one date.
  double profitOn(String date) =>
      profitToday(earnedToday: earnedOn(date), expensesToday: expensesOn(date));

  // ---------- openings / current balances (base only, no ledger row) ----------

  /// Opening edit (Settings): cash base becomes [value]. No ledger row,
  /// no double count — the same value set twice stays the same value.
  Future<void> setCashOpening(double value) async {
    money['cashBase'] = roundMoney(value);
    money['cashOpening'] = roundMoney(value);
    await _afterMoneyChange();
  }

  /// Set Cash in Shop to [desiredCurrent] now: base = desired − ledger
  /// sum, so the live balance lands exactly on [desiredCurrent]. No
  /// ledger row, no Earned / Profit.
  Future<void> setCashBalance(double desiredCurrent) async {
    money['cashBase'] = roundMoney(desiredCurrent - _ledgerCashSum());
    await _afterMoneyChange();
  }

  /// Opening edit (Settings): load base for [company] becomes [value].
  Future<void> setLoadOpening(String company, double value) async {
    final base = Map<String, dynamic>.from(
      (money['loadBase'] as Map?) ?? <String, dynamic>{},
    );
    base[company] = roundMoney(value);
    money['loadBase'] = base;
    await _afterMoneyChange();
  }

  /// Set a company's load to [desiredCurrent] now (base = desired −
  /// ledger sum). No ledger row.
  Future<void> setLoadBalance(String company, double desiredCurrent) async {
    final base = Map<String, dynamic>.from(
      (money['loadBase'] as Map?) ?? <String, dynamic>{},
    );
    base[company] = roundMoney(desiredCurrent - _ledgerLoadSum(company));
    money['loadBase'] = base;
    await _afterMoneyChange();
  }

  /// Opening edit (Settings): an online account's opening becomes [value].
  Future<void> setOnlineOpening(String name, double value) async {
    final row = col('onlineAccounts')
        .where((a) => (a['name'] as String?) == name)
        .firstOrNull;
    if (row == null) {
      await add('onlineAccounts', {
        'name': name,
        'opening': roundMoney(value),
        'balance': roundMoney(value),
        'date': Ui.todayKey(),
      });
    } else {
      await update('onlineAccounts', row['id'] as String, {
        'opening': roundMoney(value),
      });
    }
    await _afterMoneyChange();
  }

  /// Set an online account to [desiredCurrent] now: base = desired −
  /// ledger sum for that account. REPLACES the balance (does not add),
  /// posts NO ledger row, no Earned / Profit.
  Future<void> setOnlineBalance(String name, double desiredCurrent) async {
    final opening = roundMoney(desiredCurrent - _ledgerAccountSum(name));
    final row = col('onlineAccounts')
        .where((a) => (a['name'] as String?) == name)
        .firstOrNull;
    if (row == null) {
      await add('onlineAccounts', {
        'name': name,
        'opening': opening,
        'balance': roundMoney(desiredCurrent),
        'date': Ui.todayKey(),
      });
    } else {
      await update('onlineAccounts', row['id'] as String, {'opening': opening});
    }
    await _afterMoneyChange();
  }

  /// Throws the exact insufficient-funds error when [account] cannot
  /// cover [amount]. The check uses the ledger-computed balance. Cash in
  /// Shop is never checked.
  void _requireOnlineFunds(String account, double amount) {
    final bal = onlineBalance(account);
    if (bal + 0.005 < amount) {
      throw StateError(
        'Not enough in $account — you have Rs ${bal.toStringAsFixed(0)}, '
        'you tried to send Rs ${amount.toStringAsFixed(0)}.',
      );
    }
  }

  /// Cash floor (web v16.1e fix 5): refuses any spend that would drive
  /// Cash in Shop below zero. Same message style as the online
  /// rejection. Nothing is clamped, nothing is invented.
  void _requireCash(double amount) {
    final bal = cashBalance;
    if (bal + 0.005 < amount) {
      throw StateError(
        'Not enough in Cash — you have ${rs(bal)}, '
        'you tried ${rs(amount)}.',
      );
    }
  }

  // ---------- ONE fee store (web v16.1e fix 4) ----------
  // [etRates] is the single store every online fee reads: the Online
  // page form, Quick Sale and invoice lines. `money['onlineRates']` is
  // kept only as a mirror for old builds — nothing in this app reads it.

  /// Fee rate (Rs per Rs 1,000) for 'send' or 'withdraw'.
  double etRateFor(String kind) {
    final def = kind == 'withdraw' ? 20.0 : 10.0;
    return (etRates[kind] as num?)?.toDouble() ?? def;
  }

  /// Saves new fee rates to the one store (and mirrors them for old
  /// builds). Rates are never invented: defaults are send 10, withdraw
  /// 20 per Rs 1,000.
  Future<void> setEtRates({double? send, double? withdraw}) async {
    if (send != null && send >= 0) etRates['send'] = roundMoney(send);
    if (withdraw != null && withdraw >= 0) {
      etRates['withdraw'] = roundMoney(withdraw);
    }
    money['onlineRates'] = Map<String, dynamic>.from(etRates);
    await _saveProfileDoc();
    notifyListeners();
  }

  /// One-time fee migration: a non-default `money['onlineRates']` pair
  /// (set on the Online page / Settings before the stores were unified)
  /// wins once over a still-default [etRates]; afterwards the mirror is
  /// rewritten from [etRates] so the two can never disagree again.
  void _migrateFeeRatesOnce() {
    final legacy = (money['onlineRates'] as Map?) ?? {};
    final legacySend = (legacy['send'] as num?)?.toDouble() ?? 10;
    final legacyWithdraw = (legacy['withdraw'] as num?)?.toDouble() ?? 20;
    final legacyChanged = legacySend != 10 || legacyWithdraw != 20;
    final etChanged =
        ((etRates['send'] as num?)?.toDouble() ?? 10) != 10 ||
        ((etRates['withdraw'] as num?)?.toDouble() ?? 20) != 20;
    if (legacyChanged && !etChanged) {
      etRates = {'send': legacySend, 'withdraw': legacyWithdraw};
    }
    money['onlineRates'] = Map<String, dynamic>.from(etRates);
  }

  /// One-time migration from the old stored balances: when the ledger is
  /// empty but stored balances are nonzero, the stored balances become
  /// the base openings ONCE (marked in money['ledgerMigrated'] so it
  /// never re-runs), then everything recomputes from base + ledger.
  Future<void> _migrateLegacyBalances() async {
    if (money['ledgerMigrated'] == true) return;
    if (moneyTxns.isNotEmpty) {
      money['ledgerMigrated'] = true;
      return;
    }
    final legacyCash =
        (money['cashBalance'] as num?)?.toDouble() ??
        (money['cashOpening'] as num?)?.toDouble() ??
        0;
    money['cashBase'] = roundMoney(legacyCash);
    final legacyLoad = money['loadBalances'];
    if (legacyLoad is Map) {
      money['loadBase'] = {
        for (final e in legacyLoad.entries)
          e.key.toString(): (e.value as num?)?.toDouble() ?? 0,
      };
    } else {
      money['loadBase'] = <String, dynamic>{};
    }
    for (final row in col('onlineAccounts')) {
      final bal = (row['balance'] as num?)?.toDouble();
      final opening = (row['opening'] as num?)?.toDouble() ?? 0;
      row['opening'] = bal ?? opening;
    }
    money['ledgerMigrated'] = true;
    await _saveProfileDoc();
  }

  // ---------- Phase 4 — Money Plan: load / online / expenses ----------

  /// Buy Load: Cash −Invested, load[company] +Worth, Profit +Bonus.
  /// Returns the bonus. Throws [ArgumentError] on non-positive invested /
  /// negative worth.
  Future<double> buyLoad({
    required String company,
    required double invested,
    required double worth,
  }) async {
    if (invested <= 0) throw ArgumentError('Invested amount must be > 0.');
    if (worth < 0) throw ArgumentError('Worth received cannot be negative.');
    // Cash floor (fix 5): a Buy Load is paid from Cash — refuse it
    // when Cash cannot cover the investment.
    _requireCash(invested);
    final result = buyLoadMath(invested: invested, worth: worth);
    final id = await add('loadTxns', {
      'kind': 'buy',
      'company': company,
      'invested': invested,
      'worth': worth,
      'bonus': result.bonus,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await _postLedger(
      kind: 'load_buy',
      cat: 'load',
      cashDelta: -invested,
      loadDelta: {company: worth},
      profitDelta: result.bonus,
      amount: invested,
      company: company,
      ref: 'PKG-$id',
      recordId: id,
      desc:
          '$company load bought — invested Rs ${invested.toStringAsFixed(0)}, '
          'worth Rs ${worth.toStringAsFixed(0)}',
    );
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
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await add('loadTxns', {
      'kind': 'sell',
      'company': deductedByCompany.keys.join(', '),
      'given': given,
      'deducted': deducted,
      'commission': commission,
      'cashReceived': cashReceived,
      'deductedByCompany': {
        for (final e in deductedByCompany.entries) e.key: e.value,
      },
      'customer': customer,
      'phone': phone,
      'date': Ui.todayKey(),
      'ts': now,
    });
    await _postLedger(
      kind: 'load_sell',
      cat: 'load',
      cashDelta: effects.cashDelta,
      loadDelta: {for (final e in deductedByCompany.entries) e.key: -e.value},
      profitDelta: effects.profitDelta,
      amount: given,
      company: deductedByCompany.keys.join(', '),
      ref: 'SELL-$id',
      recordId: id,
      customer: customer,
      phone: phone,
      desc:
          '${deductedByCompany.keys.join(', ')} load sold — sold Rs '
          '${given.toStringAsFixed(0)}, deducted Rs '
          '${deducted.toStringAsFixed(0)}, commission Rs '
          '${commission.toStringAsFixed(0)}',
    );
    // Sale row so Reports / Dashboard see it: turnover = given (cash
    // collected), profit = commission only. Linked to the load txn so a
    // delete reverses both together.
    await _addSaleRecord({
      'type': 'load',
      'desc': 'Load sold (end of day)',
      'customer': customer,
      'phone': phone,
      'amount': given,
      'profit': commission,
      'payment': 'Cash',
      'loadTxnId': id,
      'date': Ui.todayKey(),
      'ts': now,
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
  /// A Send that the account cannot cover throws the exact
  /// insufficient-funds [StateError] and moves nothing. Returns the fee
  /// charged (0 for deposits).
  Future<double> recordOnlineTxn({
    required String account,
    required String kind, // 'send' | 'withdraw' | 'deposit'
    required double amount,
    String customer = '',
    String phone = '',
  }) async {
    if (amount <= 0) throw ArgumentError('Amount must be > 0.');
    // ONE fee store (fix 4): the rate comes from etRates, never from a
    // second store.
    final rate = etRateFor(kind);
    final fee = kind == 'deposit' ? 0.0 : onlineFeeFor(amount, rate);
    if (kind == 'send') _requireOnlineFunds(account, amount);
    final effects = onlineTxnEffects(kind: kind, amount: amount, fee: fee);
    // Cash floor (fix 5): a Withdraw hands cash out (amount − fee) and
    // a Deposit moves cash into the account — refuse either when Cash
    // cannot cover it. A Send brings cash in, so it never needs Cash.
    if (effects.cashDelta < 0) _requireCash(-effects.cashDelta);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await add('etxns', {
      'provider': account,
      'type': kind,
      'amount': amount,
      'comm': fee,
      'commission': fee,
      'customer': customer,
      'phone': phone,
      'date': Ui.todayKey(),
      'ts': now,
    });
    await _postLedger(
      kind: 'online_$kind',
      cat: 'online',
      cashDelta: effects.cashDelta,
      accountDelta: {account: effects.accountDelta},
      profitDelta: effects.profitDelta,
      amount: amount,
      account: account,
      pocket: account,
      ref: 'ET-$id',
      recordId: id,
      customer: customer,
      phone: phone,
      desc:
          '$account $kind Rs ${amount.toStringAsFixed(0)}'
          '${fee > 0 ? ' (fee Rs ${fee.toStringAsFixed(0)})' : ''}',
    );
    if (kind != 'deposit') {
      // Turnover = full amount, profit = fee only (same rule as v15).
      await _addSaleRecord({
        'type': 'online',
        'desc': '$account ${kind == 'send' ? 'Send' : 'Withdraw'}',
        'customer': customer,
        'phone': phone,
        'amount': amount,
        'profit': fee,
        'payment': account,
        'etxnId': id,
        'date': Ui.todayKey(),
        'ts': now,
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
  /// An online pocket that cannot cover the amount throws the exact
  /// insufficient-funds [StateError]. Returns the expense record id.
  Future<String> addExpensePocket({
    required String desc,
    required double amount,
    required String pocket,
    String category = 'General',
  }) async {
    if (amount <= 0) throw ArgumentError('Amount must be > 0.');
    final isCash = pocket == 'Cash';
    final isOnline =
        !isCash &&
        (isOnlinePocket(pocket) ||
            col('onlineAccounts').any((a) => (a['name'] as String?) == pocket));
    if (isOnline) _requireOnlineFunds(pocket, amount);
    // Cash floor (fix 5): a Cash expense must not drive Cash below zero.
    if (isCash) _requireCash(amount);
    final id = await add('expenses', {
      'desc': desc,
      'category': category,
      'amount': amount,
      'pocket': pocket,
      'payment': pocket,
      'date': Ui.todayKey(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    await _postLedger(
      kind: 'expense',
      cat: 'expense',
      cashDelta: isCash ? -amount : 0,
      accountDelta: isCash || !isOnline ? const {} : {pocket: -amount},
      amount: amount,
      account: isCash ? '' : pocket,
      pocket: pocket,
      ref: 'EXP-$id',
      recordId: id,
      desc: desc,
    );
    return id;
  }

  // ---------- Phase 4 — Printing: quick vs linked ----------

  /// Quick Print (small / unknown customer): type + pages + amount only,
  /// no name. Adds to the Printing total for the date. Flat pricing —
  /// Total = pages × rate; the old `flatRate` switch no longer prices
  /// anything and is kept only so old callers still compile.
  Future<void> quickPrint({
    required String type,
    required int pages,
    required double amount,
    required String source,
    bool flatRate = true,
    String breakdown = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final jobId = await add('printing', {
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
      'ts': now,
    });
    await _addSaleRecord({
      'type': 'printing',
      'desc': '$type × $pages',
      'customer': '',
      'phone': '',
      'amount': amount,
      'profit': amount,
      'qty': pages,
      'payment': 'Cash',
      'printJobId': jobId,
      'date': Ui.todayKey(),
      'ts': now,
    });
    await _postLedger(
      kind: 'print',
      cat: 'printing',
      cashDelta: amount,
      profitDelta: amount,
      amount: amount,
      ref: 'PRT-$jobId',
      recordId: jobId,
      desc: '$type × $pages',
    );
  }

  /// Linked Print (big job): customer name + phone required, status
  /// Pending → Done. Payment Cash (cash up now) or Udhar (Balance Due up).
  Future<String> linkedPrint({
    required String type,
    required int pages,
    required double amount,
    required String source,
    bool flatRate = true,
    required String customer,
    required String phone,
    String breakdown = '',
    String payment = 'Cash',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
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
      'ts': now,
    });
    await _addSaleRecord({
      'type': 'printing',
      'desc': '$type × $pages — $customer',
      'customer': customer,
      'phone': phone,
      'amount': amount,
      'profit': amount,
      'qty': pages,
      'payment': payment,
      'printJobId': id,
      'date': Ui.todayKey(),
      'ts': now,
    });
    final isCash = payment == 'Cash';
    await _postLedger(
      kind: 'print',
      cat: 'printing',
      cashDelta: isCash ? amount : 0,
      profitDelta: amount,
      amount: amount,
      udhar: isCash ? 0 : amount,
      ref: 'PRT-$id',
      recordId: id,
      customer: customer,
      phone: phone,
      desc: '$type × $pages — $customer',
    );
    if (!isCash) {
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

  /// Provider account for an online invoice line, from its [provider]
  /// field or its name ('Jazz…' → JazzCash, 'Easypaisa…' → Easypaisa,
  /// 'UBL…' → UBL, '…Khyber…' → Bank of Khyber).
  String _onlineProviderFor(InvoiceLine line, String pocket) {
    final p = (line.provider ?? '').trim();
    if (p.isNotEmpty) return p;
    final n = line.name;
    if (n.contains('Jazz')) return 'JazzCash';
    if (n.contains('Easypaisa')) return 'Easypaisa';
    if (n.contains('UBL')) return 'UBL';
    if (n.contains('Khyber') || n.contains('BoK')) return 'Bank of Khyber';
    if (pocket != 'Cash' && pocket != 'Udhar') return pocket;
    return 'Easypaisa';
  }

  static bool _isPrintServiceName(String name) => RegExp(
    r'photocopy|photo|b&w|colour|color|id card|print',
    caseSensitive: false,
  ).hasMatch(name);

  /// Creates a mixed invoice: stock + printing + service + online +
  /// recharge lines in ONE invoice.
  ///
  /// Money (one ledger row per group, all linked by invoiceNo):
  /// * product / service / printing groups — Paid-now share into the
  ///   picked pocket (Cash or an online account — money INTO an account
  ///   is never blocked), the rest Udhar;
  /// * online Send lines — the full transfer leg moves the provider
  ///   account, only the Paid share of the fee is cash in;
  /// * recharge lines — a load_sell per line (Load down by the full
  ///   deducted amount, Cash up by the Paid share only, rest Udhar).
  /// An online Send line the provider cannot cover refuses the WHOLE
  /// invoice before anything is saved (exact insufficient-funds error).
  ///
  /// Printing lines ALSO create a 'printing' history record; service
  /// lines create Pending orders + to-dos as before. Stock goes down per
  /// stock line; Balance Due up by (Total − Paid). Returns the invoice
  /// number. Throws when paid > total.
  /// Idempotency keys for invoice saves (web v16.1e fix 6): a
  /// double-tap on Save re-uses the same key and returns the first
  /// invoice's number instead of posting twice. In-memory only — a
  /// double-tap is one process, one form.
  final Map<String, String> _invoiceSaveKeys = {};

  /// Idempotency keys for standalone sale saves (fix 6, same rule).
  final Map<String, String> _saleSaveKeys = {};

  /// Creates a mixed invoice (see [_createInvoiceInner]). The
  /// [idempotencyKey] guards a double-tap on Save: the second call
  /// returns the first invoice's number without posting again.
  Future<String> createInvoice({
    required List<InvoiceLine> lines,
    required double paidNow,
    required String pocket, // Cash / Easypaisa / JazzCash / UBL / BoK / Udhar
    String customer = '',
    String phone = '',
    String address = '',
    String? idempotencyKey,
  }) async {
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      final existing = _invoiceSaveKeys[idempotencyKey];
      if (existing != null) return existing;
    }
    try {
      return await _createInvoiceInner(
        lines: lines,
        paidNow: paidNow,
        pocket: pocket,
        customer: customer,
        phone: phone,
        address: address,
        idempotencyKey: idempotencyKey,
      );
    } catch (e) {
      if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
        _invoiceSaveKeys.remove(idempotencyKey);
      }
      rethrow;
    }
  }

  Future<String> _createInvoiceInner({
    required List<InvoiceLine> lines,
    required double paidNow,
    required String pocket,
    String customer = '',
    String phone = '',
    String address = '',
    String? idempotencyKey,
  }) async {
    if (lines.isEmpty) throw ArgumentError('Invoice has no lines.');
    final totals = invoiceTotals(lines, paidNow);
    if (paidNow > totals.total + 0.01) {
      throw ArgumentError('Paid now cannot be more than the total.');
    }
    // Insufficient funds first: an online SEND line takes money OUT of
    // the provider account — refuse the whole invoice before anything
    // is saved. Money paid INTO an account is never refused.
    for (final line in lines) {
      if (line.kind != 'online') continue;
      if (line.name.toLowerCase().contains('withdraw')) continue;
      final provider = _onlineProviderFor(line, pocket);
      final txnAmt = line.txnAmount ?? line.price;
      _requireOnlineFunds(provider, txnAmt);
    }
    // Groups for the Paid-now split (proportional to group totals).
    // A 'custom' line is a free-text invoice-only line: it counts in the
    // 'sales' group (money + profit, no stock, no order, no service
    // created) exactly like the web v16b port. Computed BEFORE any
    // write, so the cash-floor check below sees the whole invoice.
    double sumKind(String kind) =>
        lines.where((l) => l.kind == kind).fold(0.0, (a, l) => a + l.total);
    final prodTotal = sumKind('product') + sumKind('custom');
    final prodProfit = lines
        .where((l) => l.kind == 'product' || l.kind == 'custom')
        .fold(0.0, (a, l) => a + l.total); // no buy cost stored: margin = price
    final svcTotal = sumKind('service');
    final printTotal = sumKind('printing');
    final onlineFeeTotal = lines
        .where((l) => l.kind == 'online')
        .fold(0.0, (a, l) => a + (l.txnAmount != null ? l.price : l.total));
    final rchTotal = sumKind('recharge');
    final rchCommTotal = lines
        .where((l) => l.kind == 'recharge')
        .fold(0.0, (a, l) => a + rechargeCommissionFor(l.total));
    final groups = <({String cat, double total, double profit})>[];
    if (prodTotal > 0) {
      groups.add((cat: 'sales', total: prodTotal, profit: prodProfit));
    }
    if (svcTotal > 0) {
      groups.add((cat: 'services', total: svcTotal, profit: svcTotal));
    }
    if (printTotal > 0) {
      groups.add((cat: 'printing', total: printTotal, profit: printTotal));
    }
    if (onlineFeeTotal > 0) {
      groups.add((
        cat: 'online',
        total: onlineFeeTotal,
        profit: onlineFeeTotal,
      ));
    }
    if (rchTotal > 0) {
      groups.add((cat: 'load', total: rchTotal, profit: rchCommTotal));
    }
    final alloc = allocPaid(groups, paidNow);
    double allocPaidFor(String cat) =>
        alloc.where((a) => a.cat == cat).firstOrNull?.paid ?? 0;
    final isCashPocket = pocket == 'Cash';
    // Cash floor (fix 5): the whole invoice must not drive Cash below
    // zero — a Withdraw line hands cash out, a Send line brings the
    // transfer + fee share in. Refused before anything is saved.
    var projectedCash = isCashPocket ? paidNow : 0.0;
    final onPaid = allocPaidFor('online');
    var onPaidUsed = 0.0;
    for (final line in lines.where((l) => l.kind == 'online')) {
      final isWithdraw = line.name.toLowerCase().contains('withdraw');
      final txnAmt = line.txnAmount ?? line.price;
      final fee = line.txnAmount != null
          ? line.price
          : onlineFeeFor(line.price, etRateFor('send'));
      final feeShare = onlineFeeTotal > 0
          ? roundMoney(onPaid * fee / onlineFeeTotal)
          : 0.0;
      onPaidUsed = roundMoney(onPaidUsed + feeShare);
      // Udhar Send posts NO cash leg (fix 2); every other online line
      // moves cash exactly like its own screen does.
      if (pocket == 'Udhar' && !isWithdraw) continue;
      projectedCash += isWithdraw
          ? roundMoney(-txnAmt + feeShare)
          : roundMoney(txnAmt + feeShare);
    }
    if (isCashPocket) projectedCash += allocPaidFor('load');
    if (projectedCash < 0) _requireCash(-projectedCash);
    // Udhar online Send (fix 2): the transfer the customer owes sits
    // on their Khata on top of the invoice due (which only carries the
    // fee). Stored on the invoice so a delete reverses it in full.
    final onlineUdharExtra = pocket == 'Udhar'
        ? lines
              .where(
                (l) =>
                    l.kind == 'online' &&
                    !l.name.toLowerCase().contains('withdraw'),
              )
              .fold(0.0, (a, l) => a + (l.txnAmount ?? l.price))
        : 0.0;
    final number = nextInvoiceNumberForToday();
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      // Recorded synchronously, before the first await below, so a
      // second tap in the same frame sees it and returns this number.
      _invoiceSaveKeys[idempotencyKey] = number;
    }
    final date = Ui.todayKey();
    final now = DateTime.now().millisecondsSinceEpoch;
    // v1.1.0+9: the invoice carries BOTH shapes — `lines` (app) and
    // `items` (web) — so a sale deleted on either side finds its line,
    // its stock link and its money share without fuzzy matching.
    final lineMaps = lines
        .map(
          (l) => {
            'kind': l.kind,
            'name': l.name,
            'price': l.price,
            'qty': l.qty,
            'total': l.total,
            'provider': l.provider,
            'txnAmount': l.txnAmount,
            'productId': l.productId,
          },
        )
        .toList();
    final itemMaps = lines
        .map(
          (l) => {
            'id': l.productId ?? '',
            'cat': l.kind,
            'name': l.name,
            'price': l.price,
            'qty': l.qty,
            'total': l.total,
            'provider': l.provider,
            'txnAmount': l.txnAmount,
            'productId': l.productId,
          },
        )
        .toList();
    await add('invoices', {
      'number': number,
      'customer': customer,
      'phone': phone,
      'address': address,
      'lines': lineMaps,
      'items': itemMaps,
      'subtotal': totals.subtotal,
      'total': totals.total,
      'paid': paidNow,
      'due': totals.due,
      'udharExtra': roundMoney(onlineUdharExtra),
      'pocket': pocket,
      'date': date,
      'ts': now,
    });
    // Sale records + stock / orders / to-dos / printing history.
    // Online + recharge lines get their sale records in their own
    // sections below (with ET- / RCH- ids) — not here, never twice.
    for (final line in lines) {
      if (line.kind == 'online' || line.kind == 'recharge') continue;
      final profit = switch (line.kind) {
        'product' => line.total,
        'service' || 'printing' => line.total,
        _ => line.total,
      };
      await _addSaleRecord({
        'type': line.kind,
        'desc': line.name,
        'customer': customer,
        'phone': phone,
        'amount': line.total,
        'profit': profit,
        'qty': line.qty,
        'payment': pocket,
        'invoice': number,
        'invoiceNo': number,
        'productId': line.productId,
        // v1.1.0+9: items[] is the web's stock link — a product sale
        // deleted on the web restores stock from it. (buy 0: the app
        // stores no buy cost; margin = price.)
        'items': line.kind == 'product' && line.productId != null
            ? [
                {
                  'id': line.productId,
                  'name': line.name,
                  'price': line.price,
                  'buy': 0,
                  'qty': line.qty,
                  'cat': 'product',
                },
              ]
            : null,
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
          'invoiceNo': number,
          'date': date,
          'ts': now,
        });
        final order = col('orders').firstWhere((o) => o['id'] == orderId);
        await addTodoForOrder(order);
      }
      if (line.kind == 'printing' ||
          (line.kind == 'service' && _isPrintServiceName(line.name))) {
        await add('printing', {
          'ptype': line.name,
          'desc': line.name,
          'pages': line.qty,
          'rate': line.qty > 0 ? line.total / line.qty : line.total,
          'total': line.total,
          'customer': customer,
          'phone': phone,
          'kind': customer.isNotEmpty ? 'linked' : 'small',
          'status': customer.isNotEmpty ? 'Pending' : 'Done',
          'payment': pocket,
          'invoiceNo': number,
          'source': 'Invoice $number',
          'date': date,
          'ts': now,
        });
      }
    }
    // Ledger: one row per product / service / printing group.
    for (final a in alloc) {
      if (a.total <= 0) continue;
      if (a.cat == 'online' || a.cat == 'load') continue;
      await _postLedger(
        kind: 'sale',
        cat: a.cat,
        date: date,
        cashDelta: isCashPocket ? a.paid : 0,
        accountDelta: isCashPocket || pocket == 'Udhar'
            ? const {}
            : {pocket: a.paid},
        profitDelta: a.profit,
        amount: a.total,
        udhar: a.udhar,
        account: isCashPocket ? '' : pocket,
        pocket: pocket,
        ref: 'INV-$number',
        invoiceNo: number,
        customer: customer,
        phone: phone,
        desc: 'Invoice $number — ${a.cat}',
      );
    }
    // Ledger: online lines, one row each (full transfer leg).
    final onlineLines = lines.where((l) => l.kind == 'online').toList();
    // onPaid / onPaidUsed were declared above for the cash-floor
    // projection; reset the running share for the ledger loop.
    onPaidUsed = 0.0;
    for (var idx = 0; idx < onlineLines.length; idx++) {
      final line = onlineLines[idx];
      final isWithdraw = line.name.toLowerCase().contains('withdraw');
      final provider = _onlineProviderFor(line, pocket);
      final txnAmt = line.txnAmount ?? line.price;
      final fee = line.txnAmount != null
          ? line.price
          : onlineFeeFor(line.price, etRateFor('send'));
      final feeShare = onlineFeeTotal > 0
          ? (idx == onlineLines.length - 1
                ? roundMoney(onPaid - onPaidUsed)
                : roundMoney(onPaid * fee / onlineFeeTotal))
          : 0.0;
      onPaidUsed = roundMoney(onPaidUsed + feeShare);
      final fx = onlineTxnEffects(
        kind: isWithdraw ? 'withdraw' : 'send',
        amount: txnAmt,
        fee: fee,
      );
      // Cash leg uses the PAID share of the fee (the rest is Udhar);
      // the transfer leg itself always moves in full. Udhar Send posts
      // NO cash leg (fix 2) — the customer paid nothing, so no Cash is
      // invented; the transfer they owe sits in `udhar` + the Khata.
      final cashLeg = pocket == 'Udhar' && !isWithdraw
          ? 0.0
          : isWithdraw
          ? roundMoney(-txnAmt + feeShare)
          : roundMoney(txnAmt + feeShare);
      final now2 = DateTime.now().millisecondsSinceEpoch;
      final recId = await add('etxns', {
        'provider': provider,
        'type': isWithdraw ? 'withdraw' : 'send',
        'amount': txnAmt,
        'comm': fee,
        'commission': fee,
        'customer': customer,
        'phone': phone,
        'invoiceNo': number,
        'date': date,
        'ts': now2,
      });
      await _postLedger(
        kind: isWithdraw ? 'online_withdraw' : 'online_send',
        cat: 'online',
        date: date,
        cashDelta: cashLeg,
        accountDelta: {provider: fx.accountDelta},
        profitDelta: fee,
        amount: txnAmt,
        // Udhar Send: the customer owes transfer + fee − paid share.
        udhar: pocket == 'Udhar' && !isWithdraw
            ? roundMoney(txnAmt + fee - feeShare)
            : roundMoney(fee - feeShare),
        account: provider,
        pocket: provider,
        ref: 'ET-$recId',
        recordId: recId,
        invoiceNo: number,
        customer: customer,
        phone: phone,
        desc:
            '$provider ${isWithdraw ? 'withdraw' : 'send'} Rs '
            '${txnAmt.toStringAsFixed(0)} — Invoice $number',
      );
      await _addSaleRecord({
        'id': 'ET-$recId',
        'type': 'online',
        'desc': '${line.name} Rs ${txnAmt.toStringAsFixed(0)}',
        'customer': customer,
        'phone': phone,
        'amount': fee,
        'profit': fee,
        'payment': pocket,
        'invoice': number,
        'invoiceNo': number,
        'etxnId': recId,
        'date': date,
        'ts': now2,
      });
    }
    // Ledger: recharge lines, one load_sell row each.
    final rchLines = lines.where((l) => l.kind == 'recharge').toList();
    final ldPaid = allocPaidFor('load');
    var ldPaidUsed = 0.0;
    for (var idx = 0; idx < rchLines.length; idx++) {
      final line = rchLines[idx];
      final amt = line.total;
      final comm = rechargeCommissionFor(amt);
      final network = line.provider ?? line.name.replaceAll(' Recharge', '');
      final share = rchTotal > 0
          ? (idx == rchLines.length - 1
                ? roundMoney(ldPaid - ldPaidUsed)
                : roundMoney(ldPaid * amt / rchTotal))
          : 0.0;
      ldPaidUsed = roundMoney(ldPaidUsed + share);
      final saleId = 'RCH-${newId('rch')}';
      await _addSaleRecord({
        'id': saleId,
        'type': 'recharge',
        'desc': '$network Rs ${amt.toStringAsFixed(0)}',
        'customer': customer,
        'phone': phone,
        'amount': amt,
        'profit': comm,
        'network': network,
        'payment': pocket,
        'invoice': number,
        'invoiceNo': number,
        'date': date,
        'ts': now,
      });
      await _postLedger(
        kind: 'load_sell',
        cat: 'load',
        date: date,
        cashDelta: isCashPocket ? share : 0,
        accountDelta: isCashPocket || pocket == 'Udhar'
            ? const {}
            : {pocket: share},
        loadDelta: {network: -roundMoney(amt - comm)},
        profitDelta: comm,
        amount: amt,
        udhar: roundMoney(amt - share),
        company: network,
        pocket: pocket,
        ref: saleId,
        recordId: saleId,
        invoiceNo: number,
        customer: customer,
        phone: phone,
        desc:
            '$network recharge Rs ${amt.toStringAsFixed(0)} — '
            'Invoice $number',
      );
    }
    if (customer.isNotEmpty) {
      await saveCustomer(
        name: customer,
        phone: phone,
        address: address,
        // Udhar online Send (fix 2): the transfer owed rides on top of
        // the invoice due (which only carries the fee) — Balance Due
        // rises by transfer + fee, so a create+delete cycle can never
        // drive it negative.
        balanceDelta: roundMoney(totals.due + onlineUdharExtra),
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
    final paid = amount.clamp(0, bal).toDouble();
    await update('customers', customerId, {
      'balance': roundMoney(bal - paid),
      'lastPayment': 'Cash',
      'lastVisit': Ui.todayKey(),
    });
    await _postLedger(
      kind: 'udhar_pay',
      cat: 'udhar',
      cashDelta: paid,
      amount: paid,
      ref: 'UDH-$customerId-${DateTime.now().millisecondsSinceEpoch}',
      recordId: customerId,
      customer: (row['name'] as String?) ?? '',
      phone: (row['phone'] as String?) ?? '',
      desc: 'Udhar payment received',
    );
    return roundMoney(bal - paid);
  }

  /// One-khata customer profile: spent split by category, ONE Balance Due
  /// total, last visit, pending jobs. A completion sale for an
  /// invoice-born order is skipped — the invoice sale already counted
  /// that charge, so counting the remainder again would double Total
  /// Spent.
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
      final orderId = (s['orderId'] as String?) ?? '';
      if (orderId.isNotEmpty) {
        final order = col('orders')
            .where((o) => o['id'] == orderId)
            .firstOrNull;
        if (((order?['invoiceNo'] as String?) ?? '').isNotEmpty) continue;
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
  /// name/phone and payment pocket. Read from the ledger (the one money
  /// truth). Categories: Sales, Printing, Services, Load, Online. Each:
  /// earned (profit), cash received, udhar given, commission/fee earned.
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
    String? catFor(String cat) => switch (cat) {
      'sales' => 'Sales',
      'printing' => 'Printing',
      'services' => 'Services',
      'load' => 'Load',
      'online' => 'Online',
      _ => null,
    };
    for (final t in moneyTxns) {
      final d = (t['date'] as String?) ?? '';
      if (d.compareTo(from) < 0 || d.compareTo(to) > 0) continue;
      final cat = catFor((t['cat'] as String?) ?? '');
      if (cat == null) continue;
      if (customer.isNotEmpty) {
        final name = (t['customer'] as String?) ?? '';
        final ph = (t['phone'] as String?) ?? '';
        if (!name.toLowerCase().contains(customer.toLowerCase()) &&
            !ph.contains(customer)) {
          continue;
        }
      }
      final pay = (t['pocket'] as String?) ?? '';
      if (payment.isNotEmpty && pay != payment) continue;
      final row = cats[cat]!;
      final profit = _txnProfit(t);
      row['earned'] = row['earned']! + profit;
      final cashIn =
          (_txnCash(t) > 0 ? _txnCash(t) : 0) +
          _txnAcctBy(t).values.where((v) => v > 0).fold(0.0, (a, v) => a + v);
      row['cash'] = row['cash']! + cashIn;
      row['udhar'] = row['udhar']! + _num(t, 'udhar');
      if (cat == 'Load' || cat == 'Online') {
        row['commission'] = row['commission']! + profit;
      }
    }
    return cats;
  }

  /// Cash Close for today, computed from the day's ledger rows (every
  /// kind counts: Udhar payments received, sale receipts into online
  /// accounts, expenses from online accounts, cash-in, openings).
  /// Closing only saves a snapshot — it NEVER overwrites balances (the
  /// ledger is the truth). Returns null when the day is already closed.
  Future<Map<String, dynamic>?> closeDay() async {
    final today = Ui.todayKey();
    if (col('cashDays').any((d) => d['date'] == today)) return null;
    final open = dayOpening(today);
    final close = cashClose(
      cashStarted: (open['cash'] as num).toDouble(),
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
            'started':
                ((open['accounts'] as Map)[a['name']] as num?)?.toDouble() ?? 0,
            'now': onlineBalance((a['name'] as String?) ?? ''),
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
    notifyListeners();
    return record;
  }

  // ---------- Cash In ----------

  /// Cash In — money from another source (e.g. personal money). Posts
  /// one `cash_in` ledger row (profit = amount, counts as Earned), a
  /// Sales record "Cash In — <source>", raises the chosen pocket and
  /// Total. Deletable via deleteRecord('sales', id) with full reversal.
  /// Returns the sale record id.
  Future<String> addCashIn({
    required String source,
    required double amount,
    String pocket = 'Cash',
    String date = '',
    String note = '',
  }) async {
    final src = source.trim();
    if (src.isEmpty) {
      throw ArgumentError('Enter the source — e.g. Personal money');
    }
    if (amount <= 0) throw ArgumentError('Amount must be more than 0.');
    final d = date.isEmpty ? Ui.todayKey() : date;
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = newId('ci');
    final desc =
        'Cash In — $src${note.trim().isNotEmpty ? ' · ${note.trim()}' : ''}';
    final saleId = await _addSaleRecord({
      'id': 'CI-$id',
      'type': 'cash_in',
      'desc': desc,
      'customer': '',
      'phone': '',
      'amount': amount,
      'profit': amount,
      'payment': pocket,
      'date': d,
      'ts': now,
    });
    final isCash = pocket == 'Cash';
    await _postLedger(
      kind: 'cash_in',
      cat: 'cash_in',
      date: d,
      cashDelta: isCash ? amount : 0,
      accountDelta: isCash ? const {} : {pocket: amount},
      profitDelta: amount,
      amount: amount,
      account: isCash ? '' : pocket,
      pocket: pocket,
      ref: 'CI-$id',
      recordId: saleId,
      desc: desc,
    );
    return saleId;
  }

  // ---------- Monthly shop expenses ----------

  /// Monthly shop expenses live in the profile doc under
  /// 'monthlyShopExpenses': [{id, name, amount, paid: {monthKey:
  /// expenseRecordId}}]. Payments are normal expense records.
  List<Map<String, dynamic>> get monthlyShopExpenses {
    final list = profile['monthlyShopExpenses'];
    if (list is List) {
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  /// Adds a monthly expense definition. Refuses a duplicate name.
  Future<void> addMonthlyShopExpense({
    required String name,
    required double amount,
  }) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Enter a name.');
    if (amount <= 0) throw ArgumentError('Amount must be more than 0.');
    final list = monthlyShopExpenses;
    if (list.any(
      (e) =>
          ((e['name'] as String?) ?? '').toLowerCase() == clean.toLowerCase(),
    )) {
      throw ArgumentError('An expense named "$clean" already exists.');
    }
    list.add({
      'id': newId('mse'),
      'name': clean,
      'amount': amount,
      'paid': <String, dynamic>{},
    });
    profile['monthlyShopExpenses'] = list;
    await _saveProfileDoc();
    notifyListeners();
  }

  /// Removes a monthly expense definition. Past payment records stay.
  Future<void> removeMonthlyShopExpense(String id) async {
    final list = monthlyShopExpenses;
    list.removeWhere((e) => e['id'] == id);
    profile['monthlyShopExpenses'] = list;
    await _saveProfileDoc();
    notifyListeners();
  }

  /// Marks this month's payment as paid: creates a normal expense from
  /// [pocket] (with the insufficient-funds check when the pocket is
  /// online) and records paid[monthKey]. Returns the expense record id,
  /// or the existing one when already paid this month, or null when the
  /// definition does not exist.
  Future<String?> markMonthlyPaid(String id, {String pocket = 'Cash'}) async {
    final list = monthlyShopExpenses;
    final i = list.indexWhere((e) => e['id'] == id);
    if (i < 0) return null;
    final monthKey = Ui.monthKey();
    final paid = Map<String, dynamic>.from(
      (list[i]['paid'] as Map?) ?? <String, dynamic>{},
    );
    if (paid[monthKey] is String) return paid[monthKey] as String;
    final expenseId = await addExpensePocket(
      desc: (list[i]['name'] as String?) ?? 'Monthly expense',
      amount: (list[i]['amount'] as num?)?.toDouble() ?? 0,
      pocket: pocket,
      category: 'Monthly',
    );
    paid[monthKey] = expenseId;
    list[i]['paid'] = paid;
    profile['monthlyShopExpenses'] = list;
    await _saveProfileDoc();
    notifyListeners();
    return expenseId;
  }

  /// Unmarks a month's payment: deletes that month's payment expense
  /// (reversing the money) and clears paid[monthKey].
  Future<void> unmarkMonthlyPaid(String id, String monthKey) async {
    final list = monthlyShopExpenses;
    final i = list.indexWhere((e) => e['id'] == id);
    if (i < 0) return;
    final paid = Map<String, dynamic>.from(
      (list[i]['paid'] as Map?) ?? <String, dynamic>{},
    );
    final expenseId = paid[monthKey];
    if (expenseId is String) {
      await deleteRecord('expenses', expenseId);
      paid.remove(monthKey);
      list[i]['paid'] = paid;
      profile['monthlyShopExpenses'] = list;
      await _saveProfileDoc();
      notifyListeners();
    }
  }

  /// (paid, total) monthly expense definitions for [monthKey].
  ({int paid, int total}) monthlyPaidCount(String monthKey) {
    final list = monthlyShopExpenses;
    var paidCount = 0;
    for (final e in list) {
      final paid = (e['paid'] as Map?) ?? {};
      if (paid[monthKey] is String) paidCount++;
    }
    return (paid: paidCount, total: list.length);
  }

  /// Unpaid monthly shop expenses for [monthKey].
  double unpaidMonthlyShopExpenses(String monthKey) {
    var total = 0.0;
    for (final e in monthlyShopExpenses) {
      final paid = (e['paid'] as Map?) ?? {};
      if (paid[monthKey] is! String) {
        total += (e['amount'] as num?)?.toDouble() ?? 0;
      }
    }
    return roundMoney(total);
  }

  /// Secondary Total = Total Money − this month's unpaid monthly shop
  /// expenses (the "With expenses" dashboard view).
  double secondaryTotal() =>
      roundMoney(totalMoneyNow() - unpaidMonthlyShopExpenses(Ui.monthKey()));

  // ---------- Dashboard view + fonts (persist only; UI owns presentation) ----------

  String get dashboardView =>
      (profile['dashboardView'] as String?) ?? 'current';

  String get fontFamily => (profile['fontFamily'] as String?) ?? 'Poppins';

  Future<void> setDashboardView(String v) async {
    profile['dashboardView'] = v == 'expenses' ? 'expenses' : 'current';
    await _saveProfileDoc();
    notifyListeners();
  }

  Future<void> setFontFamily(String f) async {
    profile['fontFamily'] =
        const ['Poppins', 'Syne', 'Outfit', 'Inter', 'System'].contains(f)
        ? f
        : 'Poppins';
    await _saveProfileDoc();
    notifyListeners();
  }

  // ---------- Printing services (flat price list) ----------

  /// Group of a printing service name: 'Photo' | 'Colour' | 'B&W' | ''.
  /// Photo: names containing Photo / Glossy / Passport. Colour: names
  /// starting with Color / Colour. B&W: names starting with B&W, or
  /// exactly 'Photocopy'.
  String printGroupOf(String serviceName) {
    final n = serviceName.toLowerCase();
    // 'Photocopy' contains 'photo' — the exact match must win over the
    // Photo contains-check, or it would land in the wrong group.
    if (n == 'photocopy') return 'B&W';
    if (n.contains('photo') || n.contains('glossy') || n.contains('passport')) {
      return 'Photo';
    }
    if (n.startsWith('color') || n.startsWith('colour')) return 'Colour';
    if (n.startsWith('b&w')) return 'B&W';
    return '';
  }

  /// Printing services (cat 'Printing'), in Photo / Colour / B&W order.
  List<Map<String, dynamic>> printingServices() {
    const order = {'Photo': 0, 'Colour': 1, 'B&W': 2, '': 3};
    final list = services
        .where((s) => (s['cat'] as String?) == 'Printing')
        .toList();
    list.sort(
      (a, b) => order[printGroupOf((a['name'] as String?) ?? '')]!.compareTo(
        order[printGroupOf((b['name'] as String?) ?? '')]!,
      ),
    );
    return list;
  }

  /// Every service that is NOT printing.
  List<Map<String, dynamic>> nonPrintingServices() =>
      services.where((s) => (s['cat'] as String?) != 'Printing').toList();

  /// Flat per-unit price of a service from the Services List, 0 when the
  /// service is missing.
  double printRateForService(String serviceName) {
    final row = services
        .where((s) => (s['name'] as String?) == serviceName)
        .firstOrNull;
    return (row?['price'] as num?)?.toDouble() ?? 0;
  }

  /// Change one service's price in the single Services List (the price
  /// list the Printing tab, the invoice + Print picker and Quick Sale
  /// all read from). Old bills keep their saved totals — this only
  /// changes future bills. No-op when the id is unknown.
  Future<void> updateServicePrice(String id, double price) async {
    final i = services.indexWhere((e) => (e['id'] as String?) == id);
    if (i < 0) return;
    services[i] = {...services[i], 'price': price};
    await _saveProfileDoc();
    notifyListeners();
  }

  /// Makes sure the real printing price list exists: adds any missing
  /// printing service by name (never duplicates), moves Scanning to
  /// 'Online Services' when it sits in 'Printing', and removes the old
  /// duplicates 'B&W A4 Print' / 'Colour A4 Print' when 'B&W print L' /
  /// 'Color Printing L' exists. Called in init().
  Future<void> ensurePrintingServices() async {
    var changed = false;
    for (final (name, cat, price) in kSeedServices) {
      if (cat != 'Printing' && name != 'Scanning') continue;
      if (services.any((s) => (s['name'] as String?) == name)) continue;
      services.add({
        'id': newId('sv'),
        'name': name,
        'cat': cat,
        'price': price,
      });
      changed = true;
    }
    for (final s in services) {
      if ((s['name'] as String?) == 'Scanning' &&
          (s['cat'] as String?) == 'Printing') {
        s['cat'] = 'Online Services';
        changed = true;
      }
    }
    final hasBwL = services.any((s) => (s['name'] as String?) == 'B&W print L');
    final hasColL = services.any(
      (s) => (s['name'] as String?) == 'Color Printing L',
    );
    final before = services.length;
    services.removeWhere(
      (s) =>
          ((s['name'] as String?) == 'B&W A4 Print' && hasBwL) ||
          ((s['name'] as String?) == 'Colour A4 Print' && hasColL),
    );
    if (services.length != before) changed = true;
    if (changed) {
      await _saveProfileDoc();
      notifyListeners();
    }
  }

  // ---------- Deletes (by linked record id, with full reversal) ----------

  Map<String, dynamic>? _byId(String coll, String id) =>
      col(coll).where((r) => (r['id'] as String?) == id).firstOrNull;

  Map<String, dynamic>? _findInvoice(String numberOrId) =>
      col('invoices')
          .where((i) => i['number'] == numberOrId || i['id'] == numberOrId)
          .firstOrNull;

  /// Invoice lines in EITHER shape: app invoices carry `lines` (kind),
  /// web invoices carry `items` (cat). Normalised to kind / name /
  /// price / qty / total / productId so both sides read both shapes.
  List<Map<String, dynamic>> _invLines(Map<String, dynamic> inv) {
    final raw = (inv['lines'] as List?) ?? (inv['items'] as List?) ?? [];
    return raw.map((l) {
      final m = Map<String, dynamic>.from(l as Map);
      final qty = (m['qty'] as num?)?.toInt() ?? 1;
      final total = _num(m, 'total') != 0
          ? _num(m, 'total')
          : _num(m, 'price') * qty;
      return {
        'kind': (m['kind'] as String?) ?? (m['cat'] as String?) ?? '',
        'name': (m['name'] as String?) ?? '',
        'price': _num(m, 'price'),
        'qty': qty,
        'total': total,
        'productId': (m['productId'] as String?) ?? (m['id'] as String?) ?? '',
        'provider': (m['provider'] as String?) ?? '',
      };
    }).toList();
  }

  /// The ledger group a sale type's line belongs to (mirrors the web's
  /// delLedgerCat): product/custom -> sales, service -> services,
  /// printing -> printing, online -> online, recharge/load -> load.
  static String _saleLedgerCat(String type) => switch (type) {
    'product' || 'custom' => 'sales',
    'service' => 'services',
    'printing' => 'printing',
    'online' => 'online',
    'recharge' || 'load' => 'load',
    _ => '',
  };

  /// Finds a sale's invoice without an invoiceNo stamp (web-created
  /// sales carry none): same date + customer + a line whose name and
  /// total match the sale, as the web's delFindInvoiceForSale does.
  Map<String, dynamic>? _findInvoiceForSale(Map<String, dynamic> sale) {
    final desc = (sale['desc'] as String?) ?? '';
    final amount = _num(sale, 'amount');
    final date = (sale['date'] as String?) ?? '';
    final customer = (sale['customer'] as String?) ?? '';
    for (final inv in col('invoices')) {
      if ((inv['date'] as String?) != date) continue;
      if (((inv['customer'] as String?) ?? '') != customer) continue;
      final hit = _invLines(inv).any((l) {
        final name = (l['name'] as String?) ?? '';
        return name.isNotEmpty &&
            desc.isNotEmpty &&
            (desc == name || desc.startsWith(name) || name.startsWith(desc)) &&
            (_num(l, 'total') - amount).abs() < 0.01;
      });
      if (hit) return inv;
    }
    return null;
  }

  /// Reverses one sale's share of its invoice's group ledger rows
  /// (allocPaid-proportional, exactly as the web does) and removes the
  /// line from the invoice, shrinking the bill — so the self-heal can
  /// never re-post the deleted line's money from the surviving invoice.
  /// The invoice shell stays (total 0 when its last line goes) so
  /// linked orders are never orphaned. Returns the reversed legs.
  Future<Map<String, double>> _reverseInvoiceLineShare(
    Map<String, dynamic> inv,
    Map<String, dynamic> sale,
  ) async {
    final out = {'cash': 0.0, 'profit': 0.0, 'amount': 0.0};
    final number = (inv['number'] as String?) ?? (inv['id'] as String?) ?? '';
    final type = (sale['type'] as String?) ?? '';
    final cat = _saleLedgerCat(type);
    if (cat.isEmpty || number.isEmpty) return out;
    final lines = _invLines(inv);
    final lineTotal = _num(sale, 'amount');
    final groupTotal = lines
        .where((l) => _saleLedgerCat((l['kind'] as String?) ?? '') == cat)
        .fold(0.0, (a, l) => a + _num(l, 'total'));
    if (groupTotal <= 0) return out;
    final share = (lineTotal / groupTotal).clamp(0.0, 1.0);
    double red(double v) => roundMoney(v * (1 - share));
    for (final t in List.of(
      moneyTxns.where(
        (t) =>
            (t['invoiceNo'] as String?) == number &&
            (t['cat'] as String?) == cat &&
            (t['kind'] as String?) == 'sale',
      ),
    )) {
      final tid = t['id'] as String;
      out['cash'] = (out['cash'] ?? 0) + roundMoney(_txnCash(t) * share);
      out['profit'] = (out['profit'] ?? 0) + roundMoney(_txnProfit(t) * share);
      out['amount'] =
          (out['amount'] ?? 0) + roundMoney(_num(t, 'amount') * share);
      final newCash = red(_txnCash(t));
      final newProfit = red(_txnProfit(t));
      final newAmount = red(_num(t, 'amount'));
      final newUdhar = red(_num(t, 'udhar'));
      final newLoadBy = {
        for (final e in _txnLoadBy(t).entries) e.key: red(e.value),
      };
      final newAcctBy = {
        for (final e in _txnAcctBy(t).entries) e.key: red(e.value),
      };
      final empty =
          newCash.abs() < 0.005 &&
          newProfit.abs() < 0.005 &&
          newAmount.abs() < 0.005 &&
          newUdhar.abs() < 0.005 &&
          newLoadBy.values.every((v) => v.abs() < 0.005) &&
          newAcctBy.values.every((v) => v.abs() < 0.005);
      if (empty) {
        await remove('moneyTxns', tid);
      } else {
        await update('moneyTxns', tid, {
          'cash': newCash,
          'cashDelta': newCash,
          'profit': newProfit,
          'profitDelta': newProfit,
          'amount': newAmount,
          'udhar': newUdhar,
          'load': newLoadBy.values.fold(0.0, (a, v) => a + v),
          'loadDelta': newLoadBy,
          'acct': newAcctBy.values.fold(0.0, (a, v) => a + v),
          'accountDelta': newAcctBy,
        });
      }
    }
    // Remove the line from the invoice (both shapes) and shrink the
    // bill: paid falls by its paid share, due follows total − paid.
    final desc = (sale['desc'] as String?) ?? '';
    bool lineMatch(Map<String, dynamic> l) {
      final name = (l['name'] as String?) ?? '';
      return name.isNotEmpty &&
          desc.isNotEmpty &&
          (desc == name || desc.startsWith(name) || name.startsWith(desc)) &&
          (_num(l, 'total') - lineTotal).abs() < 0.01;
    }

    final patch = <String, dynamic>{};
    for (final key in ['lines', 'items']) {
      final raw = (inv[key] as List?) ?? [];
      if (raw.isEmpty) continue;
      final kept = raw
          .map((l) => Map<String, dynamic>.from(l as Map))
          .where((l) => !lineMatch(l))
          .toList();
      if (kept.length != raw.length) patch[key] = kept;
    }
    if (patch.isNotEmpty) {
      final totalBefore = _num(inv, 'total');
      final paidBefore = _num(inv, 'paid');
      final newTotal = (totalBefore - lineTotal)
          .clamp(0, double.infinity)
          .toDouble();
      final paidShare = totalBefore > 0
          ? roundMoney(paidBefore * (lineTotal / totalBefore))
          : 0.0;
      final newPaid = (paidBefore - paidShare)
          .clamp(0, double.infinity)
          .toDouble();
      patch['subtotal'] = roundMoney(
        (_num(inv, 'subtotal') != 0 ? _num(inv, 'subtotal') : totalBefore) -
            lineTotal,
      ).clamp(0, double.infinity);
      patch['total'] = roundMoney(newTotal);
      patch['paid'] = roundMoney(newPaid);
      patch['due'] = roundMoney(newTotal - newPaid);
      await update('invoices', inv['id'] as String, patch);
    }
    return out;
  }

  /// Stock-back candidates for one deleted product sale, in order:
  /// the sale's items[] (web shape), its productId/qty (app shape),
  /// and the invoice line. Deduped by id+qty so one line restores once.
  List<({String id, String name, int qty, double buy, double sell})>
  _saleStockCandidates(Map<String, dynamic> sale, Map<String, dynamic>? inv) {
    final cands =
        <({String id, String name, int qty, double buy, double sell})>[];
    for (final it in (sale['items'] as List?) ?? []) {
      final m = Map<String, dynamic>.from(it as Map);
      cands.add((
        id: (m['id'] as String?) ?? '',
        name: (m['name'] as String?) ?? (sale['desc'] as String?) ?? '',
        qty: (m['qty'] as num?)?.toInt() ?? 0,
        buy: _num(m, 'buy'),
        sell: _num(m, 'price') != 0 ? _num(m, 'price') : _num(m, 'sell'),
      ));
    }
    final pid = (sale['productId'] as String?) ?? '';
    if (pid.isNotEmpty) {
      final qty = (sale['qty'] as num?)?.toInt() ?? 1;
      cands.add((
        id: pid,
        name: (sale['desc'] as String?) ?? '',
        qty: qty,
        buy: 0,
        sell: qty > 0 ? roundMoney(_num(sale, 'amount') / qty) : 0,
      ));
    }
    if (inv != null) {
      final desc = (sale['desc'] as String?) ?? '';
      for (final l in _invLines(inv)) {
        if ((l['kind'] as String?) != 'product') continue;
        final name = (l['name'] as String?) ?? '';
        if (name.isEmpty ||
            !(desc == name || desc.startsWith(name) || name.startsWith(desc))) {
          continue;
        }
        cands.add((
          id: (l['productId'] as String?) ?? '',
          name: name,
          qty: (l['qty'] as num?)?.toInt() ?? 1,
          buy: 0,
          sell: _num(l, 'price'),
        ));
      }
    }
    final seen = <String>{};
    return cands
        .where((c) => c.qty > 0 && seen.add('${c.id}|${c.qty}'))
        .toList();
  }

  /// Puts [qty] of one product back into Stock. If the row exists it is
  /// incremented; if the product was deleted from Stock meanwhile, the
  /// row is re-created with its ORIGINAL id (the return is a deliberate
  /// new fact, so its tombstone — if any — is lifted; otherwise the
  /// next snapshot would drop the returned row again) so the qty stays
  /// visible and sellable. Never silently drops the qty.
  Future<int> _restoreStockQty(
    String id,
    String name,
    int qty,
    double buy,
    double sell,
  ) async {
    if (qty <= 0 || name.isEmpty) return 0;
    final list = _cols['stock']!;
    var i = id.isNotEmpty ? list.indexWhere((e) => e['id'] == id) : -1;
    if (i < 0) {
      i = list.indexWhere(
        (e) =>
            ((e['name'] as String?) ?? '').trim().toLowerCase() ==
            name.trim().toLowerCase(),
      );
    }
    if (i >= 0) {
      await adjustStock(list[i]['id'] as String, qty);
      return qty;
    }
    final rowId = id.isNotEmpty ? id : newId('stock');
    _deletedIds.remove(rowId);
    profile['deletedIds'] = _deletedIds.toList();
    final row = <String, dynamic>{
      'id': rowId,
      'name': name,
      'brand': '',
      'cat': 'Other',
      'desc': 'Returned — re-created on delete',
      'buy': buy,
      'sell': sell,
      'qty': qty,
      'imei': '',
      'code': '',
    };
    _cols['stock']!.add(row);
    notifyListeners();
    if (_online) {
      await _trackedWrite(
        () => _ref('stock').doc(rowId).set(_firestoreSafe(row)),
      );
    }
    return qty;
  }

  /// Customer return: put a deleted product sale's sold qty back into
  /// Stock (see [_saleStockCandidates] / [_restoreStockQty]).
  Future<int> _restoreSaleStock(
    Map<String, dynamic> sale,
    Map<String, dynamic>? inv,
  ) async {
    var restored = 0;
    for (final c in _saleStockCandidates(sale, inv)) {
      restored += await _restoreStockQty(c.id, c.name, c.qty, c.buy, c.sell);
    }
    return restored;
  }

  /// Deletes a record AND all its ledger rows (by ref / recordId /
  /// invoiceNo) AND reverses stock qty / Balance Due / customer spent
  /// where relevant, then notifies. Deleting a Customer / Stock item /
  /// Service never deletes its invoices or sales. Deleting an invoice
  /// also removes its linked sale records, print jobs, service orders
  /// and to-dos. A deleted id is tombstoned so a Firestore snapshot
  /// cannot resurrect it.
  Future<void> deleteRecord(String coll, String id) async {
    final removedIds = <String>{id};
    Future<void> rm(String c, String rid) async {
      removedIds.add(rid);
      await remove(c, rid);
    }

    Future<void> rmLedgerWhere(bool Function(Map<String, dynamic>) test) async {
      for (final t in List.of(moneyTxns.where(test))) {
        await rm('moneyTxns', t['id'] as String);
      }
    }

    Future<void> rmSalesWhere(bool Function(Map<String, dynamic>) test) async {
      for (final s in List.of(col('sales').where(test))) {
        await rm('sales', s['id'] as String);
      }
    }

    /// Removes an order's completion sale + its ledger rows + its to-do
    /// + the order itself.
    Future<void> deleteOrderLinks(String orderId) async {
      for (final s in List.of(
        col('sales').where((s) => s['orderId'] == orderId),
      )) {
        final saleId = s['id'] as String;
        await rmLedgerWhere(
          (t) =>
              (t['recordId'] as String?) == saleId ||
              (t['ref'] as String?) == 'SL-$saleId',
        );
        await rm('sales', saleId);
      }
      for (final td in List.of(
        col('todos').where((t) => t['orderId'] == orderId),
      )) {
        await rm('todos', td['id'] as String);
      }
      await rm('orders', orderId);
    }

    switch (coll) {
      case 'invoices':
        {
          final inv = _findInvoice(id);
          if (inv == null) break;
          final number = (inv['number'] as String?) ?? (inv['id'] as String);
          for (final l in _invLines(inv)) {
            if (l['kind'] == 'product') {
              await _restoreStockQty(
                (l['productId'] as String?) ?? '',
                (l['name'] as String?) ?? '',
                (l['qty'] as num?)?.toInt() ?? 1,
                0,
                _num(l, 'price'),
              );
            }
          }
          for (final o in List.of(
            col('orders').where((o) => (o['invoiceNo'] as String?) == number),
          )) {
            await deleteOrderLinks(o['id'] as String);
          }
          // Fix 7 R2: collect the linked sale ids BEFORE removing the
          // rows — a linked sale's money may sit on an SL- row (posted
          // by an old self-heal backfill) instead of an invoiceNo row,
          // and that row must go too, or the money survives.
          final linkedSaleIds = col('sales')
              .where(
                (s) =>
                    (s['invoice'] as String?) == number ||
                    (s['invoiceNo'] as String?) == number,
              )
              .map((s) => s['id'] as String)
              .toSet();
          await rmSalesWhere(
            (s) =>
                (s['invoice'] as String?) == number ||
                (s['invoiceNo'] as String?) == number,
          );
          await rmLedgerWhere(
            (t) =>
                linkedSaleIds.contains((t['recordId'] as String?) ?? '') ||
                linkedSaleIds.contains(
                  ((t['ref'] as String?) ?? '').startsWith('SL-')
                      ? (t['ref'] as String).substring(3)
                      : '',
                ),
          );
          for (final j in List.of(
            col('printing').where((j) => (j['invoiceNo'] as String?) == number),
          )) {
            await rm('printing', j['id'] as String);
          }
          for (final e in List.of(
            col('etxns').where((e) => (e['invoiceNo'] as String?) == number),
          )) {
            await rm('etxns', e['id'] as String);
          }
          for (final td in List.of(
            col('todos').where((t) => (t['invoiceNo'] as String?) == number),
          )) {
            await rm('todos', td['id'] as String);
          }
          await rmLedgerWhere((t) => (t['invoiceNo'] as String?) == number);
          await _reverseCustomer(
            (inv['customer'] as String?) ?? '',
            (inv['phone'] as String?) ?? '',
            // Fix 2: the Udhar transfer owed rides on the invoice's
            // udharExtra — reverse it too, or the Khata keeps +5,000
            // after the invoice is gone.
            roundMoney(_num(inv, 'due') + _num(inv, 'udharExtra')),
            _num(inv, 'total'),
          );
          await rm('invoices', inv['id'] as String);
        }
      case 'sales':
        {
          final sale = _byId('sales', id);
          if (sale == null) break;
          final type = (sale['type'] as String?) ?? '';
          // v1.1.0+9: deleting an invoice-linked sale reverses ITS share
          // of the invoice's money (the old code left the money on the
          // invoice and only removed the history row — the Rs 1,000
          // "lock" custom sale kept its Cash/Profit after delete).
          final invNo = ((sale['invoiceNo'] as String?) ?? '').isNotEmpty
              ? ((sale['invoiceNo'] as String?) ?? '')
              : ((sale['invoice'] as String?) ?? '');
          final inv = invNo.isNotEmpty
              ? _findInvoice(invNo)
              : _findInvoiceForSale(sale);
          if (inv != null) {
            await _reverseInvoiceLineShare(inv, sale);
          }
          await rmLedgerWhere(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == id ||
                (t['ref'] as String?) == 'SL-$id',
          );
          if (type == 'product') {
            await _restoreSaleStock(sale, inv);
          }
          final printJobId = (sale['printJobId'] as String?) ?? '';
          if (printJobId.isNotEmpty) {
            await rmLedgerWhere(
              (t) =>
                  (t['ref'] as String?) == 'PRT-$printJobId' ||
                  (t['recordId'] as String?) == printJobId,
            );
            final job = _byId('printing', printJobId);
            if (job != null &&
                (job['invoiceNo'] as String? ?? '').isEmpty &&
                (job['payment'] as String?) != 'Cash') {
              await _reverseCustomer(
                (job['customer'] as String?) ?? '',
                (job['phone'] as String?) ?? '',
                _num(job, 'amount'),
                _num(job, 'amount'),
              );
            }
            await rm('printing', printJobId);
          }
          if (id.startsWith('ET-')) {
            await rm('etxns', id.substring(3));
          }
          final loadTxnId = (sale['loadTxnId'] as String?) ?? '';
          if (loadTxnId.isNotEmpty) {
            await rmLedgerWhere(
              (t) =>
                  (t['recordId'] as String?) == loadTxnId ||
                  (t['ref'] as String?) == 'SELL-$loadTxnId' ||
                  (t['ref'] as String?) == 'LD-$loadTxnId',
            );
            await rm('loadTxns', loadTxnId);
          }
          await rm('sales', id);
        }
      case 'loadTxns':
        {
          final rec = _byId('loadTxns', id);
          if (rec == null) break;
          var removed = moneyTxns.any(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == 'PKG-$id' ||
                (t['ref'] as String?) == 'SELL-$id' ||
                (t['ref'] as String?) == 'LD-$id',
          );
          await rmLedgerWhere(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == 'PKG-$id' ||
                (t['ref'] as String?) == 'SELL-$id' ||
                (t['ref'] as String?) == 'LD-$id',
          );
          if (!removed) {
            // One-row legacy fallback: same company + date + amount.
            final kind = (rec['kind'] as String?) ?? '';
            final fuzzy = moneyTxns.where((t) {
              if (t['date'] != rec['date']) return false;
              if (kind == 'buy') {
                return t['kind'] == 'load_buy' &&
                    t['company'] == rec['company'] &&
                    (_num(t, 'amount') - _num(rec, 'invested')).abs() < 0.01;
              }
              return t['kind'] == 'load_sell' &&
                  (_num(t, 'amount') - _num(rec, 'given')).abs() < 0.01;
            }).firstOrNull;
            if (fuzzy != null) {
              await rm('moneyTxns', fuzzy['id'] as String);
              removed = true;
            }
          }
          await rmSalesWhere((s) => s['loadTxnId'] == id);
          await rm('loadTxns', id);
        }
      case 'etxns':
        {
          final rec = _byId('etxns', id);
          if (rec == null) break;
          var removed = moneyTxns.any(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == 'ET-$id',
          );
          await rmLedgerWhere(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == 'ET-$id',
          );
          if (!removed) {
            final fuzzy = moneyTxns.where((t) {
              final k = (t['kind'] as String?) ?? '';
              return (k == 'online_send' ||
                      k == 'online_withdraw' ||
                      k == 'online_deposit') &&
                  t['account'] == rec['provider'] &&
                  t['date'] == rec['date'] &&
                  (_num(t, 'amount') - _num(rec, 'amount')).abs() < 0.01;
            }).firstOrNull;
            if (fuzzy != null) await rm('moneyTxns', fuzzy['id'] as String);
          }
          await rmSalesWhere((s) => s['id'] == 'ET-$id' || s['etxnId'] == id);
          await rm('etxns', id);
        }
      case 'expenses':
        {
          final rec = _byId('expenses', id);
          if (rec == null) break;
          await rmLedgerWhere(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == 'EXP-$id',
          );
          // Unmark any monthly payment that pointed at this expense.
          final monthly = monthlyShopExpenses;
          var changed = false;
          for (final e in monthly) {
            final paid = Map<String, dynamic>.from(
              (e['paid'] as Map?) ?? <String, dynamic>{},
            );
            final keys = paid.keys.where((k) => paid[k] == id).toList();
            for (final k in keys) {
              paid.remove(k);
              changed = true;
            }
            e['paid'] = paid;
          }
          if (changed) profile['monthlyShopExpenses'] = monthly;
          await rm('expenses', id);
        }
      case 'printing':
        {
          final job = _byId('printing', id);
          if (job == null) break;
          // Fix 7 R3: when the job came from an invoice, its line must
          // leave the invoice too (share of the invoice's printing
          // group row reversed, bill shrunk) — otherwise the invoice
          // keeps charging for a deleted print.
          final jobInvNo = (job['invoiceNo'] as String?) ?? '';
          if (jobInvNo.isNotEmpty) {
            final inv = _findInvoice(jobInvNo);
            if (inv != null) {
              final jobAmt = _num(job, 'amount') != 0
                  ? _num(job, 'amount')
                  : _num(job, 'total');
              final jobName =
                  (job['desc'] as String?) ?? (job['ptype'] as String?) ?? '';
              await _reverseInvoiceLineShare(inv, {
                'type': 'printing',
                'desc': jobName,
                'amount': jobAmt,
              });
              // The invoice line also created a sales row for this
              // print (same invoice + service) — remove it with the
              // line, or the sale lingers after its bill is gone.
              await rmSalesWhere(
                (s) =>
                    (s['invoiceNo'] as String?) == jobInvNo &&
                    (s['type'] as String?) == 'printing' &&
                    ((s['desc'] as String?) ?? '') == jobName,
              );
              // The invoice line also created a Pending order + to-do
              // for this job — remove those with it.
              for (final o in List.of(
                col('orders').where(
                  (o) =>
                      (o['invoiceNo'] as String?) == jobInvNo &&
                      ((o['service'] as String?) ?? '') == jobName &&
                      (_num(o, 'total') - jobAmt).abs() < 0.01,
                ),
              )) {
                await deleteOrderLinks(o['id'] as String);
              }
            }
          }
          // The job's money may sit on the PRT- row (canonical) or on
          // an SL- row posted for its sale record by an old self-heal
          // backfill — remove both, or the SL- row survives as a stuck
          // orphan earning.
          final saleIds = col('sales')
              .where((s) => s['printJobId'] == id)
              .map((s) => s['id'] as String)
              .toSet();
          bool isJobRow(Map<String, dynamic> t) {
            final recordId = (t['recordId'] as String?) ?? '';
            final ref = (t['ref'] as String?) ?? '';
            if (recordId == id || ref == 'PRT-$id') return true;
            if (saleIds.contains(recordId)) return true;
            return saleIds.any((s) => ref == 'SL-$s');
          }

          // Exact ref first (fix 7 R6): the PRT- row is the canonical
          // one; the fuzzy sale-link fallback stays for legacy rows.
          await rmLedgerWhere(isJobRow);
          await rmSalesWhere(
            (s) => s['printJobId'] == id || s['id'] == 'PRT-$id',
          );
          if ((job['invoiceNo'] as String? ?? '').isEmpty &&
              (job['payment'] as String?) != 'Cash') {
            await _reverseCustomer(
              (job['customer'] as String?) ?? '',
              (job['phone'] as String?) ?? '',
              _num(job, 'amount'),
              _num(job, 'amount'),
            );
          }
          await rm('printing', id);
        }
      case 'orders':
        {
          if (_byId('orders', id) == null) break;
          await deleteOrderLinks(id);
        }
      case 'services':
        {
          final svc = services
              .where((s) => (s['id'] as String?) == id)
              .firstOrNull;
          if (svc == null) break;
          services.removeWhere((s) => (s['id'] as String?) == id);
          removedIds.add(id);
        }
      case 'moneyTxns':
        await rm('moneyTxns', id);
      default:
        {
          if (_cols.containsKey(coll) && _byId(coll, id) != null) {
            await rmLedgerWhere(
              (t) =>
                  (t['recordId'] as String?) == id ||
                  (t['ref'] as String?) == id,
            );
            await rm(coll, id);
          }
        }
    }
    _tombstone(removedIds);
    _refreshDerived();
    await _saveProfileDoc();
    notifyListeners();
  }

  void _tombstone(Iterable<String> ids) {
    for (final id in ids) {
      _deletedIds.add(id);
    }
    while (_deletedIds.length > 2000) {
      _deletedIds.remove(_deletedIds.first);
    }
    profile['deletedIds'] = _deletedIds.toList();
  }

  /// Plain-language preview of what [deleteRecord] will do, e.g.
  /// "Cash − Rs 1,200, Total − Rs 1,200, Profit − Rs 1,200, Stock +2
  /// back. This cannot be undone."
  String describeDelete(String coll, String id) {
    String fmtRs(double v) {
      final s = rs(v.abs());
      return s.startsWith('Rs ') ? s.substring(3) : s;
    }

    String deltaPart(String label, double v) {
      if (v.abs() < 0.005) return '';
      return '$label ${v < 0 ? '−' : '+'} Rs ${fmtRs(v)}';
    }

    String moneyParts(Iterable<Map<String, dynamic>> rows) {
      // The parts describe the DELETE's effect: the ledger row's deltas
      // negated (deleting a Rs 1,200 cash sale shows "Cash − Rs 1,200").
      var cash = 0.0;
      var load = 0.0;
      var online = 0.0;
      var profit = 0.0;
      for (final t in rows) {
        cash -= _txnCash(t);
        load -= _txnLoadBy(t).values.fold(0.0, (a, v) => a + v);
        online -= _txnAcctBy(t).values.fold(0.0, (a, v) => a + v);
        profit -= _txnProfit(t);
      }
      final total = cash + load + online;
      final parts = <String>[
        deltaPart('Cash', cash),
        deltaPart('Load', load),
        deltaPart('Online', online),
        deltaPart('Total', total),
        deltaPart('Profit', profit),
      ].where((p) => p.isNotEmpty).toList();
      return parts.join(', ');
    }

    bool closedOn(String date) =>
        date.isNotEmpty && col('cashDays').any((d) => d['date'] == date);

    String closedWarning(String date) => closedOn(date)
        ? ' That day is already Closed — its saved closing will no longer match.'
        : '';

    const undo = ' This cannot be undone.';
    switch (coll) {
      case 'invoices':
        {
          final inv = _findInvoice(id);
          if (inv == null) return 'Invoice not found.$undo';
          final number = (inv['number'] as String?) ?? (inv['id'] as String);
          final rows = moneyTxns.where(
            (t) => (t['invoiceNo'] as String?) == number,
          );
          final salesCount = col('sales')
              .where(
                (s) =>
                    (s['invoice'] as String?) == number ||
                    (s['invoiceNo'] as String?) == number,
              )
              .length;
          final printsCount = col('printing')
              .where((j) => (j['invoiceNo'] as String?) == number)
              .length;
          final ordersCount = col('orders')
              .where((o) => (o['invoiceNo'] as String?) == number)
              .length;
          final todosCount = col('todos')
              .where((t) => (t['invoiceNo'] as String?) == number)
              .length;
          var stockBack = 0;
          for (final l in _invLines(inv)) {
            if (l['kind'] == 'product') {
              stockBack += (l['qty'] as num?)?.toInt() ?? 0;
            }
          }
          final parts = <String>[];
          final m = moneyParts(rows);
          if (m.isNotEmpty) parts.add(m);
          parts.add(
            'Removes $salesCount sale(s), $printsCount print job(s), '
            '$ordersCount order(s) and $todosCount to-do(s).',
          );
          if (stockBack > 0) parts.add('Stock +$stockBack back.');
          return '${parts.join(' ')}${closedWarning((inv['date'] as String?) ?? '')}$undo';
        }
      case 'sales':
        {
          final sale = _byId('sales', id);
          if (sale == null) return 'Sale not found.$undo';
          final type = (sale['type'] as String?) ?? '';
          final invNo = ((sale['invoiceNo'] as String?) ?? '').isNotEmpty
              ? ((sale['invoiceNo'] as String?) ?? '')
              : ((sale['invoice'] as String?) ?? '');
          final inv = invNo.isNotEmpty
              ? _findInvoice(invNo)
              : _findInvoiceForSale(sale);
          // The money that goes: the sale's share of its invoice group
          // rows (scaled by line/group total) plus its direct rows.
          var share = 1.0;
          final cat = _saleLedgerCat(type);
          List<Map<String, dynamic>> groupRows = [];
          if (inv != null && cat.isNotEmpty) {
            final number =
                (inv['number'] as String?) ?? (inv['id'] as String?) ?? '';
            final lines = _invLines(inv);
            final groupTotal = lines
                .where(
                  (l) => _saleLedgerCat((l['kind'] as String?) ?? '') == cat,
                )
                .fold(0.0, (a, l) => a + _num(l, 'total'));
            if (groupTotal > 0) {
              share = (_num(sale, 'amount') / groupTotal).clamp(0.0, 1.0);
            }
            groupRows = moneyTxns
                .where(
                  (t) =>
                      (t['invoiceNo'] as String?) == number &&
                      (t['cat'] as String?) == cat &&
                      (t['kind'] as String?) == 'sale',
                )
                .map((t) {
                  final m = Map<String, dynamic>.from(t);
                  m['cashDelta'] = roundMoney(_txnCash(t) * share);
                  m['cash'] = m['cashDelta'];
                  m['profitDelta'] = roundMoney(_txnProfit(t) * share);
                  m['profit'] = m['profitDelta'];
                  m['amount'] = roundMoney(_num(t, 'amount') * share);
                  m['udhar'] = roundMoney(_num(t, 'udhar') * share);
                  m['loadDelta'] = {
                    for (final e in _txnLoadBy(t).entries)
                      e.key: roundMoney(e.value * share),
                  };
                  m['accountDelta'] = {
                    for (final e in _txnAcctBy(t).entries)
                      e.key: roundMoney(e.value * share),
                  };
                  return m;
                })
                .toList();
          }
          final directRows = moneyTxns.where(
            (t) =>
                (t['recordId'] as String?) == id ||
                (t['ref'] as String?) == id ||
                (t['ref'] as String?) == 'SL-$id' ||
                (t['ref'] as String?) ==
                    'PRT-${(sale['printJobId'] as String?) ?? ''}' ||
                (t['ref'] as String?) ==
                    'SELL-${(sale['loadTxnId'] as String?) ?? ''}',
          );
          final parts = <String>[];
          if (type == 'product') {
            final back = _saleStockCandidates(
              sale,
              inv,
            ).fold(0, (a, c) => a + c.qty);
            if (back > 0) parts.add('Stock +$back back.');
          }
          final m = moneyParts([...groupRows, ...directRows]);
          if (m.isNotEmpty) parts.add(m);
          if (((sale['orderId'] as String?) ?? '').isNotEmpty) {
            parts.add('The order stays Completed.');
          }
          if (parts.isEmpty) return 'Deletes this sale record.$undo';
          return '${parts.join(' ')}${closedWarning((sale['date'] as String?) ?? '')}$undo';
        }
      case 'loadTxns':
      case 'etxns':
      case 'expenses':
      case 'printing':
      case 'orders':
        {
          final rec = _byId(coll, id);
          if (rec == null) return 'Record not found.$undo';
          final date = (rec['date'] as String?) ?? '';
          Iterable<Map<String, dynamic>> rows;
          if (coll == 'loadTxns') {
            rows = moneyTxns.where(
              (t) =>
                  (t['recordId'] as String?) == id ||
                  (t['ref'] as String?) == 'PKG-$id' ||
                  (t['ref'] as String?) == 'SELL-$id' ||
                  (t['ref'] as String?) == 'LD-$id',
            );
          } else if (coll == 'etxns') {
            rows = moneyTxns.where(
              (t) =>
                  (t['recordId'] as String?) == id ||
                  (t['ref'] as String?) == 'ET-$id',
            );
          } else if (coll == 'expenses') {
            rows = moneyTxns.where(
              (t) =>
                  (t['recordId'] as String?) == id ||
                  (t['ref'] as String?) == 'EXP-$id',
            );
          } else if (coll == 'printing') {
            rows = moneyTxns.where(
              (t) =>
                  (t['recordId'] as String?) == id ||
                  (t['ref'] as String?) == 'PRT-$id',
            );
          } else {
            rows = moneyTxns.where(
              (t) =>
                  (t['recordId'] as String?) == id ||
                  (t['ref'] as String?) == 'SL-$id',
            );
            // Completion sale of this order, if any.
            final sale = col('sales')
                .where((s) => s['orderId'] == id)
                .firstOrNull;
            if (sale != null) {
              rows = [
                ...rows,
                ...moneyTxns.where(
                  (t) => (t['recordId'] as String?) == sale['id'],
                ),
              ];
            }
          }
          final m = moneyParts(rows);
          final extra =
              coll == 'printing' &&
                  (rec['invoiceNo'] as String? ?? '').isEmpty &&
                  (rec['payment'] as String?) != 'Cash'
              ? ' Balance Due − Rs ${fmtRs(_num(rec, 'amount'))}.'
              : '';
          if (m.isEmpty && extra.isEmpty) {
            return 'Deletes this record.$undo';
          }
          return '$m$extra${closedWarning(date)}$undo';
        }
      case 'customers':
        {
          final row = _byId('customers', id);
          if (row == null) return 'Customer not found.$undo';
          final name = (row['name'] as String?) ?? '';
          final phone = (row['phone'] as String?) ?? '';
          final invCount = col('invoices').where((i) {
            return (i['customer'] as String?) == name ||
                (i['phone'] as String?) == phone;
          }).length;
          final saleCount = col('sales')
              .where(
                (s) =>
                    (s['customer'] as String?) == name ||
                    (s['phone'] as String?) == phone,
              )
              .length;
          return 'Deletes this customer — used in $invCount invoice(s) and '
              '$saleCount sale(s) — those stay.$undo';
        }
      case 'stock':
        {
          final row = _byId('stock', id);
          if (row == null) return 'Stock item not found.$undo';
          final invCount = col('invoices').where((i) {
            final lines = (i['lines'] as List?) ?? [];
            return lines.any(
              (l) =>
                  (Map<String, dynamic>.from(l as Map)['productId']
                      as String?) ==
                  id,
            );
          }).length;
          final saleCount = col('sales')
              .where((s) => s['productId'] == id)
              .length;
          return 'Deletes this stock item — used in $invCount invoice(s) and '
              '$saleCount sale(s) — those stay.$undo';
        }
      case 'services':
        {
          final svc = services
              .where((s) => (s['id'] as String?) == id)
              .firstOrNull;
          if (svc == null) return 'Service not found.$undo';
          final name = (svc['name'] as String?) ?? '';
          final invCount = col('invoices').where((i) {
            final lines = (i['lines'] as List?) ?? [];
            return lines.any(
              (l) =>
                  (Map<String, dynamic>.from(l as Map)['name'] as String?) ==
                  name,
            );
          }).length;
          final saleCount = col('sales')
              .where((s) => (s['desc'] as String?) == name)
              .length;
          return 'Deletes this service — used in $invCount invoice(s) and '
              '$saleCount sale(s) — those stay.$undo';
        }
      case 'cashDays':
        {
          final row = _byId('cashDays', id);
          if (row == null) return 'Closing record not found.$undo';
          return 'Deletes the saved closing for ${(row['date'] as String?) ?? id}. '
              'That day is already Closed — its saved closing will no longer match.$undo';
        }
      default:
        return 'Deletes this record.$undo';
    }
  }

  // ---------- Self-heal ----------

  /// Exact link of one ledger row to the record that backs it, as a
  /// `'collection:id'` key — or `'invoice:<number>'` for invoice group
  /// rows (one invoice backs several group rows, so invoice keys are
  /// never single-claim). Returns null when the row names no record
  /// that still exists. No fuzzy guessing here: same-date/same-amount
  /// matching lives only in [_claimFuzzy], one-to-one.
  String? _exactRecordKey(Map<String, dynamic> t) {
    final kind = (t['kind'] as String?) ?? '';
    final cat = (t['cat'] as String?) ?? '';
    final ref = (t['ref'] as String?) ?? '';
    final recordId = (t['recordId'] as String?) ?? '';
    final invNo = (t['invoiceNo'] as String?) ?? '';
    String? live(String coll, String id, [String? mustKind]) {
      if (id.isEmpty || _deletedIds.contains(id)) return null;
      final rec = _byId(coll, id);
      if (rec == null) return null;
      if (mustKind != null && rec['kind'] != mustKind) return null;
      return '$coll:$id';
    }

    if (invNo.isNotEmpty) {
      final inv = _findInvoice(invNo);
      if (inv != null) return 'invoice:$invNo';
    }
    if (ref.startsWith('INV-')) {
      final inv = _findInvoice(ref.substring(4));
      if (inv != null) return 'invoice:${ref.substring(4)}';
    }
    if (cat == 'printing') {
      String? prtId;
      if (ref.startsWith('PRT-')) {
        prtId = ref.substring(4);
      } else if (recordId.startsWith('PRT-')) {
        prtId = recordId.substring(4);
      }
      if (prtId != null) {
        return live('printing', prtId) ?? live('sales', 'PRT-$prtId');
      }
      if (recordId.isNotEmpty) {
        return live('printing', recordId) ?? live('sales', recordId);
      }
      if (ref.isNotEmpty) return live('sales', ref);
      return null;
    }
    switch (kind) {
      case 'load_buy':
        return live('loadTxns', recordId, 'buy') ??
            (ref.startsWith('PKG-')
                ? live('loadTxns', ref.substring(4), 'buy')
                : null) ??
            live('loadTxns', ref, 'buy');
      case 'load_sell':
        if (ref.startsWith('RCH-')) {
          return live('sales', ref) ?? live('sales', recordId);
        }
        return live('loadTxns', recordId, 'sell') ??
            (ref.startsWith('SELL-')
                ? live('loadTxns', ref.substring(5), 'sell')
                : null) ??
            (ref.startsWith('LD-')
                ? live('loadTxns', ref.substring(3), 'sell')
                : null) ??
            live('loadTxns', ref, 'sell');
      case 'online_send':
      case 'online_withdraw':
      case 'online_deposit':
        return live('etxns', recordId) ??
            (ref.startsWith('ET-') ? live('etxns', ref.substring(3)) : null) ??
            live('etxns', ref);
      case 'expense':
        return live('expenses', recordId) ??
            (ref.startsWith('EXP-')
                ? live('expenses', ref.substring(4))
                : null) ??
            live('expenses', ref);
      case 'cash_in':
        if (recordId.isNotEmpty) {
          final k = live('sales', recordId);
          if (k != null) return k;
        }
        if (ref.startsWith('CI-')) return live('sales', ref);
        return null;
      case 'sale':
        if (recordId.isNotEmpty) {
          final k = live('sales', recordId);
          if (k != null) return k;
        }
        if (ref.startsWith('SL-')) return live('sales', ref.substring(3));
        if (ref.isNotEmpty) return live('sales', ref);
        return null;
      case 'service':
        if (recordId.isNotEmpty) {
          final k = live('sales', recordId) ?? live('orders', recordId);
          if (k != null) return k;
        }
        if (ref.startsWith('SL-')) {
          return live('sales', ref.substring(3)) ??
              live('orders', ref.substring(3));
        }
        if (ref.isNotEmpty) {
          return live('sales', ref) ?? live('orders', ref);
        }
        return null;
      default:
        for (final id in [recordId, ref]) {
          if (id.isEmpty) continue;
          for (final c in kCollections) {
            final k = live(c, id);
            if (k != null) return k;
          }
        }
        return null;
    }
  }

  /// Amount a ledger row is matched on: its turnover, or its profit
  /// when it carries no turnover (e.g. a bare bonus leg).
  static double _rowAmount(Map<String, dynamic> t) {
    final a = _num(t, 'amount');
    return a != 0 ? a : _txnProfit(t);
  }

  /// Fuzzy signature of an unlinked ledger row — the pool of records
  /// that could back it, and the values they must match. Null for kinds
  /// with no fuzzy pool (expense, cash_in, bonus): those prune unless
  /// exactly linked.
  String? _fuzzySignature(Map<String, dynamic> t) {
    final kind = (t['kind'] as String?) ?? '';
    final cat = (t['cat'] as String?) ?? '';
    final date = (t['date'] as String?) ?? '';
    if (cat == 'printing') return 'print|$date|${_rowAmount(t)}';
    switch (kind) {
      case 'load_buy':
        return 'buy|${t['company']}|$date|${_num(t, 'amount')}';
      case 'load_sell':
        return 'sell|$date|${_num(t, 'amount')}';
      case 'online_send':
      case 'online_withdraw':
      case 'online_deposit':
        return 'etxn|${t['account']}|$date|${_num(t, 'amount')}';
      case 'sale':
      case 'service':
        return 'sale|$date|${_rowAmount(t)}';
      default:
        return null;
    }
  }

  /// How many records could back [sig] at all (the pool size).
  int _fuzzyAvailable(String sig) {
    final p = sig.split('|');
    bool amt(double v, String s) =>
        (v - (double.tryParse(s) ?? -1)).abs() < 0.01;
    switch (p[0]) {
      case 'buy':
        return col('loadTxns')
            .where(
              (r) =>
                  r['kind'] == 'buy' &&
                  r['company'] == p[1] &&
                  r['date'] == p[2] &&
                  amt(_num(r, 'invested'), p[3]),
            )
            .length;
      case 'sell':
        return col('loadTxns')
            .where(
              (r) =>
                  r['kind'] == 'sell' &&
                  r['date'] == p[1] &&
                  amt(_num(r, 'given'), p[2]),
            )
            .length;
      case 'etxn':
        return col('etxns')
            .where(
              (r) =>
                  r['provider'] == p[1] &&
                  r['date'] == p[2] &&
                  amt(_num(r, 'amount'), p[3]),
            )
            .length;
      case 'sale':
        return col('sales')
            .where(
              (s) =>
                  s['date'] == p[1] &&
                  amt(_num(s, 'amount'), p[2]) &&
                  ((s['invoice'] as String?) ?? '').isEmpty &&
                  ((s['invoiceNo'] as String?) ?? '').isEmpty &&
                  ((s['printJobId'] as String?) ?? '').isEmpty &&
                  ((s['loadTxnId'] as String?) ?? '').isEmpty &&
                  ((s['etxnId'] as String?) ?? '').isEmpty,
            )
            .length;
      case 'print':
        var n = col('printing')
            .where((j) => j['date'] == p[1] && amt(_num(j, 'total'), p[2]))
            .length;
        n += col('sales')
            .where(
              (s) =>
                  s['type'] == 'printing' &&
                  s['date'] == p[1] &&
                  amt(_num(s, 'amount'), p[2]) &&
                  ((s['printJobId'] as String?) ?? '').isEmpty &&
                  ((s['invoiceNo'] as String?) ?? '').isEmpty,
            )
            .length;
        for (final inv in col('invoices')) {
          if (inv['date'] != p[1]) continue;
          for (final l in (inv['lines'] as List?) ?? []) {
            final lm = Map<String, dynamic>.from(l as Map);
            if (!amt(_num(lm, 'total'), p[2])) continue;
            if (lm['kind'] == 'printing' ||
                (lm['kind'] == 'service' &&
                    _isPrintServiceName((lm['name'] as String?) ?? ''))) {
              n++;
            }
          }
        }
        return n;
    }
    return 0;
  }

  /// How many already-kept rows already consume [sig]'s pool.
  int _fuzzyUsed(String sig, List<Map<String, dynamic>> kept) {
    final p = sig.split('|');
    bool amt(double v, String s) =>
        (v - (double.tryParse(s) ?? -1)).abs() < 0.01;
    switch (p[0]) {
      case 'buy':
        return kept
            .where(
              (t) =>
                  t['kind'] == 'load_buy' &&
                  t['company'] == p[1] &&
                  t['date'] == p[2] &&
                  amt(_num(t, 'amount'), p[3]),
            )
            .length;
      case 'sell':
        return kept
            .where(
              (t) =>
                  t['kind'] == 'load_sell' &&
                  !((t['ref'] as String?) ?? '').startsWith('RCH-') &&
                  t['date'] == p[1] &&
                  amt(_num(t, 'amount'), p[2]),
            )
            .length;
      case 'etxn':
        return kept
            .where(
              (t) =>
                  ((t['kind'] as String?) ?? '').startsWith('online_') &&
                  t['account'] == p[1] &&
                  t['date'] == p[2] &&
                  amt(_num(t, 'amount'), p[3]),
            )
            .length;
      case 'sale':
        return kept
            .where(
              (t) =>
                  (t['kind'] == 'sale' || t['kind'] == 'service') &&
                  ((t['invoiceNo'] as String?) ?? '').isEmpty &&
                  t['date'] == p[1] &&
                  amt(_rowAmount(t), p[2]),
            )
            .length;
      case 'print':
        return kept
            .where(
              (t) =>
                  t['cat'] == 'printing' &&
                  t['date'] == p[1] &&
                  amt(_rowAmount(t), p[2]),
            )
            .length;
    }
    return 0;
  }

  /// Claims one as-yet-unclaimed record from [sig]'s pool for the
  /// unlinked row [t] and stamps the row's ref / recordId / invoiceNo
  /// so the next delete is exact. Returns false when every matching
  /// record is already claimed (the row is then an orphan).
  bool _claimFuzzy(Map<String, dynamic> t, String sig, Set<String> claimed) {
    final p = sig.split('|');
    bool amt(double v, String s) =>
        (v - (double.tryParse(s) ?? -1)).abs() < 0.01;
    bool claim(String key, void Function() stamp) {
      if (claimed.contains(key)) return false;
      claimed.add(key);
      stamp();
      return true;
    }

    switch (p[0]) {
      case 'buy':
        for (final r in col('loadTxns')) {
          if (r['kind'] != 'buy' ||
              r['company'] != p[1] ||
              r['date'] != p[2] ||
              !amt(_num(r, 'invested'), p[3])) {
            continue;
          }
          final id = r['id'] as String;
          if (claim('loadTxns:$id', () {
            if (((t['ref'] as String?) ?? '').isEmpty) t['ref'] = 'PKG-$id';
            if (((t['recordId'] as String?) ?? '').isEmpty) {
              t['recordId'] = id;
            }
          })) {
            return true;
          }
        }
        return false;
      case 'sell':
        for (final r in col('loadTxns')) {
          if (r['kind'] != 'sell' ||
              r['date'] != p[1] ||
              !amt(_num(r, 'given'), p[2])) {
            continue;
          }
          final id = r['id'] as String;
          if (claim('loadTxns:$id', () {
            if (((t['ref'] as String?) ?? '').isEmpty) {
              t['ref'] = 'SELL-$id';
            }
            if (((t['recordId'] as String?) ?? '').isEmpty) {
              t['recordId'] = id;
            }
          })) {
            return true;
          }
        }
        return false;
      case 'etxn':
        for (final r in col('etxns')) {
          if (r['provider'] != p[1] ||
              r['date'] != p[2] ||
              !amt(_num(r, 'amount'), p[3])) {
            continue;
          }
          final id = r['id'] as String;
          if (claim('etxns:$id', () {
            if (((t['ref'] as String?) ?? '').isEmpty) t['ref'] = 'ET-$id';
            if (((t['recordId'] as String?) ?? '').isEmpty) {
              t['recordId'] = id;
            }
          })) {
            return true;
          }
        }
        return false;
      case 'sale':
        for (final s in col('sales')) {
          if (s['date'] != p[1] ||
              !amt(_num(s, 'amount'), p[2]) ||
              ((s['invoice'] as String?) ?? '').isNotEmpty ||
              ((s['invoiceNo'] as String?) ?? '').isNotEmpty ||
              ((s['printJobId'] as String?) ?? '').isNotEmpty ||
              ((s['loadTxnId'] as String?) ?? '').isNotEmpty ||
              ((s['etxnId'] as String?) ?? '').isNotEmpty) {
            continue;
          }
          final id = s['id'] as String;
          if (claim('sales:$id', () {
            if (((t['recordId'] as String?) ?? '').isEmpty) {
              t['recordId'] = id;
            }
            if (((t['ref'] as String?) ?? '').isEmpty) t['ref'] = 'SL-$id';
          })) {
            return true;
          }
        }
        return false;
      case 'print':
        for (final j in col('printing')) {
          if (j['date'] != p[1] || !amt(_num(j, 'total'), p[2])) continue;
          final id = j['id'] as String;
          if (claim('printing:$id', () {
            if (((t['ref'] as String?) ?? '').isEmpty) t['ref'] = 'PRT-$id';
            if (((t['recordId'] as String?) ?? '').isEmpty) {
              t['recordId'] = id;
            }
          })) {
            return true;
          }
        }
        for (final s in col('sales')) {
          if (s['type'] != 'printing' ||
              s['date'] != p[1] ||
              !amt(_num(s, 'amount'), p[2]) ||
              ((s['printJobId'] as String?) ?? '').isNotEmpty ||
              ((s['invoiceNo'] as String?) ?? '').isNotEmpty) {
            continue;
          }
          final id = s['id'] as String;
          if (claim('sales:$id', () {
            if (((t['recordId'] as String?) ?? '').isEmpty) {
              t['recordId'] = id;
            }
            if (((t['ref'] as String?) ?? '').isEmpty) t['ref'] = 'SL-$id';
          })) {
            return true;
          }
        }
        for (final inv in col('invoices')) {
          if (inv['date'] != p[1]) continue;
          final number =
              (inv['number'] as String?) ?? (inv['id'] as String?) ?? '';
          final lines = (inv['lines'] as List?) ?? [];
          for (var i = 0; i < lines.length; i++) {
            final lm = Map<String, dynamic>.from(lines[i] as Map);
            if (!amt(_num(lm, 'total'), p[2])) continue;
            if (lm['kind'] != 'printing' &&
                !(lm['kind'] == 'service' &&
                    _isPrintServiceName((lm['name'] as String?) ?? ''))) {
              continue;
            }
            if (claim('invline:$number:$i', () {
              if (((t['invoiceNo'] as String?) ?? '').isEmpty) {
                t['invoiceNo'] = number;
              }
            })) {
              return true;
            }
          }
        }
        return false;
    }
    return false;
  }

  /// Removes records whose parent is gone: a sale / print job / etxn /
  /// order / to-do naming an invoice that no longer exists, or a sale
  /// naming a load txn / etxn / print job / order that no longer
  /// exists. Such records must not render in any list, and the backfill
  /// below must never re-post their money. Returns the removed ids
  /// (already tombstoned).
  Future<List<String>> _pruneOrphanRecords() async {
    final removed = <String>[];
    bool invoiceGone(String? no) =>
        (no ?? '').startsWith('INV-') && _findInvoice(no!) == null;
    // Two passes: parents first, then the sales that point at them.
    for (var pass = 0; pass < 2; pass++) {
      for (final j in List.of(col('printing'))) {
        if (invoiceGone(j['invoiceNo'] as String?)) {
          removed.add(j['id'] as String);
          await remove('printing', j['id'] as String);
        }
      }
      for (final e in List.of(col('etxns'))) {
        if (invoiceGone(e['invoiceNo'] as String?)) {
          removed.add(e['id'] as String);
          await remove('etxns', e['id'] as String);
        }
      }
      for (final o in List.of(col('orders'))) {
        if (invoiceGone(o['invoiceNo'] as String?)) {
          removed.add(o['id'] as String);
          await remove('orders', o['id'] as String);
        }
      }
      for (final td in List.of(col('todos'))) {
        final invGone = invoiceGone(td['invoiceNo'] as String?);
        final orderGone =
            ((td['orderId'] as String?) ?? '').isNotEmpty &&
            _byId('orders', td['orderId'] as String) == null;
        if (invGone || orderGone) {
          removed.add(td['id'] as String);
          await remove('todos', td['id'] as String);
        }
      }
      for (final s in List.of(col('sales'))) {
        final id = s['id'] as String;
        final invGone =
            invoiceGone(s['invoiceNo'] as String?) ||
            invoiceGone(s['invoice'] as String?);
        final loadGone =
            ((s['loadTxnId'] as String?) ?? '').isNotEmpty &&
            _byId('loadTxns', s['loadTxnId'] as String) == null;
        final etxnGone =
            ((s['etxnId'] as String?) ?? '').isNotEmpty &&
            _byId('etxns', s['etxnId'] as String) == null;
        final jobGone =
            ((s['printJobId'] as String?) ?? '').isNotEmpty &&
            _byId('printing', s['printJobId'] as String) == null;
        final orderGone =
            ((s['orderId'] as String?) ?? '').isNotEmpty &&
            _byId('orders', s['orderId'] as String) == null;
        if (invGone || loadGone || etxnGone || jobGone || orderGone) {
          removed.add(id);
          await remove('sales', id);
        }
      }
    }
    if (removed.isNotEmpty) _tombstone(removed);
    return removed;
  }

  /// Self-heal (run in init(), on retrySync, and after a restore — the
  /// UI can call this too): drops tombstoned rows, prunes orphan ledger
  /// rows of EVERY kind (exact link first; unlinked rows survive only
  /// by claiming an as-yet-unclaimed matching record, one-to-one, so a
  /// same-day/same-amount twin can never hide an orphan), dedupes two
  /// rows on one record, prunes records whose parent is gone, backfills
  /// missing rows for records that have money effects but no ledger row,
  /// drops legacy Settings-opening rows, then recomputes. Returns the
  /// counts.
  Future<Map<String, int>> moneySelfHeal() async {
    var pruned = 0;
    var backfilled = 0;
    var stamped = 0;
    var droppedLegacy = 0;
    final prunedIds = <String>[];

    bool hasLedgerRef(String ref) =>
        moneyTxns.any((t) => (t['ref'] as String?) == ref);
    bool hasLedgerForRecord(String id) => moneyTxns.any(
      (t) => (t['recordId'] as String?) == id || (t['ref'] as String?) == id,
    );

    /// True when a sale's money is already posted — directly (recordId /
    /// ref is the sale id) or via its print job's PRT- row. The old
    /// backfill only checked the sale id, so every Quick/Linked print
    /// job got a SECOND SL- row on open and its Rs 200 doubled.
    bool saleHasLedger(Map<String, dynamic> s) {
      final id = s['id'] as String;
      if (hasLedgerForRecord(id)) return true;
      if (moneyTxns.any((t) => (t['ref'] as String?) == 'SL-$id')) {
        return true;
      }
      final jobId = (s['printJobId'] as String?) ?? '';
      if (jobId.isNotEmpty) {
        return moneyTxns.any(
          (t) =>
              (t['recordId'] as String?) == jobId ||
              (t['ref'] as String?) == 'PRT-$jobId',
        );
      }
      return false;
    }

    // --- Prune ---
    // Phase 0: a tombstoned id must not sit in any local list, even if
    // it got back in via a restore or a stale copy.
    var droppedTombstoned = 0;
    for (final c in kCollections) {
      final before = _cols[c]!.length;
      _cols[c]!.removeWhere((r) => _deletedIds.contains(r['id'] as String?));
      droppedTombstoned += before - _cols[c]!.length;
    }
    services.removeWhere((s) => _deletedIds.contains(s['id'] as String?));

    // Phase 1 — exact links only. A row is kept iff its recordId / ref /
    // invoiceNo resolves to a record that still exists. Udhar payments
    // and (non-Settings) opening rows have no record collection and are
    // always kept; bonus rows have no bonus records and are always
    // pruned. (The old code kept unlinked 'sale'/'service' rows
    // unconditionally and let fuzzy same-date/same-amount matches adopt
    // orphans — that is how the stuck Rs 120 / Rs 200 survived.)
    final kept = <Map<String, dynamic>>[];
    final deferred = <Map<String, dynamic>>[];
    final claimed = <String>{};
    for (final t in List.of(moneyTxns)) {
      final id = t['id'] as String;
      final kind = (t['kind'] as String?) ?? '';
      // Legacy Settings-opening rows: the value is already in base.
      if (kind == 'opening' &&
          ((t['desc'] as String?) ?? '').contains('changed in Settings')) {
        prunedIds.add(id);
        droppedLegacy++;
        continue;
      }
      if (kind == 'opening' || kind == 'udhar_pay') {
        kept.add(t);
        continue;
      }
      if (kind == 'bonus') {
        prunedIds.add(id);
        pruned++;
        continue;
      }
      final key = _exactRecordKey(t);
      if (key != null) {
        kept.add(t);
        if (!key.startsWith('invoice:')) claimed.add(key);
        continue;
      }
      deferred.add(t);
    }
    // Phase 1b — one row per record. Two rows linked to the same record
    // (e.g. a PRT- row plus a backfilled SL- row for one print job) mean
    // the money was posted twice: keep the canonical one, prune the
    // rest. Invoice keys are shared by a whole invoice's group rows and
    // are never deduped.
    {
      final byKey = <String, List<Map<String, dynamic>>>{};
      for (final t in kept) {
        final key = _exactRecordKey(t);
        if (key == null || key.startsWith('invoice:')) continue;
        final kind = (t['kind'] as String?) ?? '';
        if (kind == 'opening' || kind == 'udhar_pay') continue;
        byKey.putIfAbsent(key, () => []).add(t);
      }
      for (final rows in byKey.values) {
        if (rows.length < 2) continue;
        int canon(Map<String, dynamic> r) {
          final ref = (r['ref'] as String?) ?? '';
          if (ref.startsWith('PRT-') ||
              ref.startsWith('PKG-') ||
              ref.startsWith('SELL-') ||
              ref.startsWith('LD-') ||
              ref.startsWith('ET-') ||
              ref.startsWith('EXP-') ||
              ref.startsWith('CI-')) {
            return 0;
          }
          return 1;
        }

        rows.sort((a, b) {
          final c = canon(a).compareTo(canon(b));
          if (c != 0) return c;
          return _num(a, 'ts').compareTo(_num(b, 'ts'));
        });
        for (final extra in rows.skip(1)) {
          kept.remove(extra);
          prunedIds.add(extra['id'] as String);
          pruned++;
        }
      }
    }
    // Phase 2 — fuzzy adoption, one-to-one. An unlinked row may survive
    // only by claiming an as-yet-unclaimed matching record, and only
    // while matching records outnumber the rows already kept for that
    // signature. A deleted buy/print whose twin was re-bought the same
    // day therefore cannot hide behind the twin's record.
    for (final t in deferred) {
      final id = t['id'] as String;
      final sig = _fuzzySignature(t);
      if (sig == null) {
        prunedIds.add(id);
        pruned++;
        continue;
      }
      if (_fuzzyUsed(sig, kept) < _fuzzyAvailable(sig) &&
          _claimFuzzy(t, sig, claimed)) {
        kept.add(t);
        stamped++;
        continue;
      }
      prunedIds.add(id);
      pruned++;
    }
    for (final id in prunedIds) {
      await remove('moneyTxns', id);
    }
    if (prunedIds.isNotEmpty) _tombstone(prunedIds);

    // --- Prune orphan records (parent gone) before any backfill, so a
    // surviving record can never re-post deleted money. ---
    final prunedRecords = await _pruneOrphanRecords();

    // --- Backfill: load buys ---
    for (final pkg in col('loadTxns').where((p) => p['kind'] == 'buy')) {
      final invested = _num(pkg, 'invested');
      final worth = _num(pkg, 'worth');
      if (invested <= 0 || worth <= 0) continue; // malformed: never backfill
      final ref = 'PKG-${pkg['id']}';
      if (hasLedgerRef(ref)) continue;
      if (moneyTxns.any(
        (t) =>
            t['kind'] == 'load_buy' &&
            t['company'] == pkg['company'] &&
            t['date'] == pkg['date'] &&
            (_num(t, 'amount') - invested).abs() < 0.01,
      )) {
        continue;
      }
      final eff = buyLoadMath(invested: invested, worth: worth);
      await _postLedger(
        kind: 'load_buy',
        cat: 'load',
        date: (pkg['date'] as String?) ?? Ui.todayKey(),
        cashDelta: -invested,
        loadDelta: {(pkg['company'] as String?) ?? '': worth},
        profitDelta: eff.bonus,
        amount: invested,
        company: (pkg['company'] as String?) ?? '',
        ref: ref,
        recordId: pkg['id'] as String,
        desc: '${pkg['company']} load bought (backfilled)',
      );
      backfilled++;
    }
    // --- Backfill: load sells ---
    for (final rec in col('loadTxns').where((p) => p['kind'] == 'sell')) {
      final ref = 'SELL-${rec['id']}';
      if (hasLedgerRef(ref) || hasLedgerRef('LD-${rec['id']}')) continue;
      if (moneyTxns.any(
        (t) =>
            t['kind'] == 'load_sell' &&
            t['date'] == rec['date'] &&
            (_num(t, 'amount') - _num(rec, 'given')).abs() < 0.01,
      )) {
        continue;
      }
      final split = _deltaMap(rec['deductedByCompany']);
      final loadDelta = split.isNotEmpty
          ? {for (final e in split.entries) e.key: -e.value}
          : {
              ((rec['company'] as String?) ?? '').split(', ').first: -_num(
                rec,
                'deducted',
              ),
            };
      await _postLedger(
        kind: 'load_sell',
        cat: 'load',
        date: (rec['date'] as String?) ?? Ui.todayKey(),
        cashDelta: _num(rec, 'cashReceived'),
        loadDelta: loadDelta,
        profitDelta: _num(rec, 'commission'),
        amount: _num(rec, 'given'),
        company: (rec['company'] as String?) ?? '',
        ref: ref,
        recordId: rec['id'] as String,
        desc: 'Load sold (backfilled)',
      );
      backfilled++;
    }
    // --- Backfill: online txns (fee reads 'comm' first, then 'commission') ---
    for (final e in col('etxns')) {
      final ref = 'ET-${e['id']}';
      if (hasLedgerRef(ref)) continue;
      // An etxn that belonged to a deleted invoice was pruned above;
      // never re-post its money.
      final invNo = (e['invoiceNo'] as String?) ?? '';
      if (invNo.startsWith('INV-') && _findInvoice(invNo) == null) continue;
      if (moneyTxns.any(
        (t) =>
            ((t['kind'] as String?) ?? '').startsWith('online_') &&
            t['account'] == e['provider'] &&
            t['date'] == e['date'] &&
            (_num(t, 'amount') - _num(e, 'amount')).abs() < 0.01,
      )) {
        continue;
      }
      final fee =
          (e['comm'] as num?)?.toDouble() ??
          (e['commission'] as num?)?.toDouble() ??
          0;
      final type = (e['type'] as String?) ?? 'send';
      final fx = onlineTxnEffects(
        kind: type,
        amount: _num(e, 'amount'),
        fee: fee,
      );
      await _postLedger(
        kind: 'online_$type',
        cat: 'online',
        date: (e['date'] as String?) ?? Ui.todayKey(),
        cashDelta: fx.cashDelta,
        accountDelta: {(e['provider'] as String?) ?? '': fx.accountDelta},
        profitDelta: fx.profitDelta,
        amount: _num(e, 'amount'),
        account: (e['provider'] as String?) ?? '',
        pocket: (e['provider'] as String?) ?? '',
        ref: ref,
        recordId: e['id'] as String,
        customer: (e['customer'] as String?) ?? '',
        phone: (e['phone'] as String?) ?? '',
        desc: '${e['provider']} $type (backfilled)',
      );
      backfilled++;
    }
    // --- Backfill: expenses ---
    for (final e in col('expenses')) {
      final ref = 'EXP-${e['id']}';
      if (hasLedgerRef(ref)) continue;
      final pocket =
          (e['pocket'] as String?) ?? (e['payment'] as String?) ?? 'Cash';
      final isCash = pocket == 'Cash';
      await _postLedger(
        kind: 'expense',
        cat: 'expense',
        date: (e['date'] as String?) ?? Ui.todayKey(),
        cashDelta: isCash ? -_num(e, 'amount') : 0,
        accountDelta: isCash ? const {} : {pocket: -_num(e, 'amount')},
        amount: _num(e, 'amount'),
        account: isCash ? '' : pocket,
        pocket: pocket,
        ref: ref,
        recordId: e['id'] as String,
        desc: (e['desc'] as String?) ?? '',
      );
      backfilled++;
    }
    // --- Backfill: invoice recharge sales (RCH-) ---
    for (final x in col(
      'sales',
    ).where((s) => ((s['id'] as String?) ?? '').startsWith('RCH-'))) {
      if (hasLedgerRef(x['id'] as String)) continue;
      // An RCH sale whose invoice is gone was pruned above; never
      // re-post its money (the old code resurrected deleted invoices).
      final rchInvNo = (x['invoiceNo'] as String?) ?? '';
      if (rchInvNo.startsWith('INV-') && _findInvoice(rchInvNo) == null) {
        continue;
      }
      final amt = _num(x, 'amount');
      final comm = _num(x, 'profit');
      final network = (x['network'] as String?) ?? '';
      if (amt <= 0 || network.isEmpty) continue;
      // Fix 7 R4: rebuild the paid share from the invoice (pocket +
      // allocPaid), exactly as createInvoice posts it. Invoice recharge
      // lines carry kind 'recharge' — matching 'load' alone silently
      // skipped every rebuild. No invoice, or no recharge lines on it:
      // skip, with no cash fallback.
      var paidShare = amt;
      var payment = (x['payment'] as String?) ?? 'Cash';
      if (rchInvNo.isNotEmpty) {
        final rchInv = _findInvoice(rchInvNo);
        if (rchInv == null) continue;
        final rchLines = _invLines(rchInv)
            .where(
              (l) =>
                  (l['kind'] as String?) == 'recharge' ||
                  (l['kind'] as String?) == 'load',
            )
            .toList();
        if (rchLines.isEmpty) continue;
        final rchTotal = rchLines.fold(0.0, (a, l) => a + _num(l, 'total'));
        final rchGroups = <({String cat, double total, double profit})>[
          (
            cat: 'load',
            total: rchTotal,
            profit: rchLines.fold(
              0.0,
              (a, l) => a + rechargeCommissionFor(_num(l, 'total')),
            ),
          ),
        ];
        final rchAlloc = allocPaid(rchGroups, _num(rchInv, 'paid'));
        final ldPaid = rchAlloc.firstOrNull?.paid ?? 0;
        paidShare = rchTotal > 0 ? roundMoney(ldPaid * amt / rchTotal) : 0;
        payment = (rchInv['pocket'] as String?) ?? payment;
      }
      final isCash = payment == 'Cash';
      await _postLedger(
        kind: 'load_sell',
        cat: 'load',
        date: (x['date'] as String?) ?? Ui.todayKey(),
        cashDelta: isCash ? paidShare : 0,
        accountDelta: isCash || payment == 'Udhar'
            ? const {}
            : {payment: paidShare},
        loadDelta: {network: -roundMoney(amt - comm)},
        profitDelta: comm,
        amount: amt,
        udhar: roundMoney(amt - paidShare),
        company: network,
        pocket: payment,
        ref: x['id'] as String,
        recordId: x['id'] as String,
        invoiceNo: (x['invoiceNo'] as String?) ?? '',
        customer: (x['customer'] as String?) ?? '',
        phone: (x['phone'] as String?) ?? '',
        desc: '$network recharge Rs ${amt.toStringAsFixed(0)} (backfilled)',
      );
      backfilled++;
    }
    // --- Backfill: invoice groups (product / custom / service / printing) ---
    for (final inv in col('invoices')) {
      final number = (inv['number'] as String?) ?? (inv['id'] as String?) ?? '';
      if (number.startsWith('QS-')) continue;
      final lines = _invLines(inv);
      double groupTotal(String kind) => lines
          .where((l) => (l['kind'] as String?) == kind)
          .fold(0.0, (a, l) => a + _num(l, 'total'));
      // A 'custom' line counts in the 'sales' group too (see
      // createInvoice): money + profit, no stock, no order.
      final prodTotal = groupTotal('product') + groupTotal('custom');
      final prodProfit = col('sales')
          .where(
            (s) =>
                (s['invoice'] as String?) == number &&
                (s['type'] == 'product' || s['type'] == 'custom'),
          )
          .fold(0.0, (a, s) => a + _num(s, 'profit'));
      final svcTotal = groupTotal('service');
      final printTotal = groupTotal('printing');
      final groups = <({String cat, double total, double profit})>[];
      if (prodTotal > 0) {
        groups.add((cat: 'sales', total: prodTotal, profit: prodProfit));
      }
      if (svcTotal > 0) {
        groups.add((cat: 'services', total: svcTotal, profit: svcTotal));
      }
      if (printTotal > 0) {
        groups.add((cat: 'printing', total: printTotal, profit: printTotal));
      }
      if (groups.isEmpty) continue;
      final paid = _num(inv, 'paid');
      final pocket = (inv['pocket'] as String?) ?? 'Cash';
      final isCash = pocket == 'Cash';
      final alloc = allocPaid(groups, paid);
      for (final a in alloc) {
        if (a.total <= 0) continue;
        // v1.1.0+9: never backfill money for a line the user deleted.
        // The backfill only repairs rows lost another way, so it fires
        // only when the invoice's surviving sale records still cover
        // the group total — a deleted line leaves the group short, and
        // the money must stay deleted. (A Pending service order is the
        // one exception: its advance is real money with no sale yet.)
        final coverKinds = a.cat == 'sales'
            ? ['product', 'custom']
            : a.cat == 'services'
            ? ['service']
            : a.cat == 'printing'
            ? ['printing']
            : <String>[];
        final covered = col('sales')
            .where(
              (s) =>
                  (s['invoice'] as String?) == number &&
                  coverKinds.contains((s['type'] as String?) ?? ''),
            )
            .fold(0.0, (acc, s) => acc + _num(s, 'amount'));
        final hasPendingOrder =
            a.cat == 'services' &&
            col('orders').any(
              (o) =>
                  o['status'] != 'Completed' &&
                  (o['customer'] as String?) == inv['customer'] &&
                  (o['date'] as String?) == inv['date'] &&
                  (_num(o, 'total') - svcTotal).abs() < 0.01,
            );
        if (!hasPendingOrder && covered + 0.01 < a.total) continue;
        if (moneyTxns.any(
          (t) =>
              (t['invoiceNo'] as String?) == number &&
              t['cat'] == a.cat &&
              t['kind'] == 'sale',
        )) {
          continue;
        }
        await _postLedger(
          kind: 'sale',
          cat: a.cat,
          date: (inv['date'] as String?) ?? Ui.todayKey(),
          cashDelta: isCash ? a.paid : 0,
          accountDelta: isCash || pocket == 'Udhar'
              ? const {}
              : {pocket: a.paid},
          profitDelta: a.profit,
          amount: a.total,
          udhar: a.udhar,
          account: isCash ? '' : pocket,
          pocket: pocket,
          ref: 'INV-$number',
          invoiceNo: number,
          customer: (inv['customer'] as String?) ?? '',
          phone: (inv['phone'] as String?) ?? '',
          desc: 'Invoice $number — ${a.cat} (backfilled)',
        );
        backfilled++;
      }
    }
    // --- Backfill: standalone sales (no invoice, no load/etxn link) ---
    for (final s in col('sales')) {
      if (((s['invoice'] as String?) ?? '').isNotEmpty ||
          ((s['invoiceNo'] as String?) ?? '').isNotEmpty) {
        continue;
      }
      if (((s['loadTxnId'] as String?) ?? '').isNotEmpty ||
          ((s['etxnId'] as String?) ?? '').isNotEmpty) {
        continue;
      }
      if ((s['type'] as String?) == 'load') continue;
      if (saleHasLedger(s)) continue;
      await _postLedgerForSale(s);
      backfilled++;
    }
    // --- Backfill: print jobs with no ledger row ---
    for (final j in col('printing')) {
      if (((j['invoiceNo'] as String?) ?? '').isNotEmpty) continue;
      if (hasLedgerRef('PRT-${j['id']}')) continue;
      // The job's money may already be posted via its sale record's
      // SL- row — posting a PRT- row as well would double it.
      final jobSaleHasLedger = col('sales')
          .any((s) => s['printJobId'] == j['id'] && saleHasLedger(s));
      if (jobSaleHasLedger) continue;
      if (moneyTxns.any(
        (t) =>
            t['cat'] == 'printing' &&
            t['date'] == j['date'] &&
            (_num(t, 'amount') - _num(j, 'total')).abs() < 0.01,
      )) {
        continue;
      }
      final payment = (j['payment'] as String?) ?? 'Cash';
      final isCash = payment == 'Cash';
      await _postLedger(
        kind: 'print',
        cat: 'printing',
        date: (j['date'] as String?) ?? Ui.todayKey(),
        cashDelta: isCash ? _num(j, 'total') : 0,
        profitDelta: _num(j, 'total'),
        amount: _num(j, 'total'),
        udhar: isCash ? 0 : _num(j, 'total'),
        ref: 'PRT-${j['id']}',
        recordId: j['id'] as String,
        customer: (j['customer'] as String?) ?? '',
        phone: (j['phone'] as String?) ?? '',
        desc: '${j['desc'] ?? j['ptype'] ?? 'Print'} (backfilled)',
      );
      backfilled++;
    }
    _refreshDerived();
    await _saveProfileDoc();
    notifyListeners();
    return {
      'pruned': pruned,
      'backfilled': backfilled,
      'stamped': stamped,
      'droppedLegacyOpening': droppedLegacy,
      'droppedTombstoned': droppedTombstoned,
      'prunedRecords': prunedRecords.length,
    };
  }

  // ---------- backup / restore ----------

  String exportJson() {
    final data = <String, dynamic>{
      'profile': profile,
      'services': services,
      'etRates': etRates,
      'printRates': printRates,
      'money': money,
      'thankYouTemplate': thankYouTemplate,
      for (final c in kCollections) c: col(c),
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// True when a restore was applied locally but its Firestore push
  /// did not land (offline at restore time). The next sign-in re-pushes
  /// it (see [init]) — an offline restore wins on the next sign-in
  /// instead of silently staying local-only (fix 3).
  bool get restorePending => profile['restorePending'] == true;

  /// Pushes every local collection + the profile doc to Firestore in
  /// batched commits. Tombstoned ids are deleted on the server, never
  /// re-pushed. Returns true only when the whole push landed.
  Future<bool> _pushAllToFirestore() async {
    if (!_online) return false;
    try {
      for (final c in kCollections) {
        await _pushCollectionBatch(c, col(c));
        final tombstoned = _deletedIds.toList();
        if (tombstoned.isNotEmpty) {
          await _deleteCollectionBatch(c, tombstoned);
        }
      }
      await _saveProfileDoc();
      return true;
    } catch (_) {
      lastSyncFailed = true;
      return false;
    }
  }

  /// Restores a backup (see [exportJson]). Returns true only after the
  /// Firestore push lands (fix 3) — the UI must not report success
  /// before that. When offline, the restore still applies locally and
  /// is flagged [restorePending], so the next sign-in pushes it and it
  /// wins over the server copy. Tombstones are respected: rows deleted
  /// before the backup was taken stay deleted (they are dropped locally
  /// AND deleted on the server, never pushed back).
  Future<bool> restoreJson(String jsonText) async {
    final data = jsonDecode(jsonText) as Map<String, dynamic>;
    if (data['profile'] is Map) {
      profile = Map<String, dynamic>.from(data['profile'] as Map);
      // UNION the backup's tombstones into the local set — never
      // replace it (same stale-profile hazard as _loadFromFirestore).
      _deletedIds.addAll(
        ((profile['deletedIds'] as List?) ?? []).map((e) => e.toString()),
      );
      profile['deletedIds'] = _deletedIds.toList();
      final backupSeq = (profile['clearSeq'] as num?)?.toInt() ?? 0;
      if (backupSeq > _clearSeq) _clearSeq = backupSeq;
      profile['clearSeq'] = _clearSeq;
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
    if (data['money'] is Map) {
      money = Map<String, dynamic>.from(data['money'] as Map);
    }
    for (final c in kCollections) {
      if (data[c] is List) {
        final rows = (data[c] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        // Replace local lists. Tombstoned rows are dropped locally AND
        // deleted on the server by the push below — the old code pushed
        // them back, resurrecting deleted data.
        _cols[c] = rows
            .where((row) => !_deletedIds.contains(row['id'] as String?))
            .toList();
      }
    }
    var pushed = true;
    if (_online) {
      pushed = await _pushAllToFirestore();
    }
    profile['restorePending'] = !pushed;
    await _saveProfileDoc();
    await moneySelfHeal();
    notifyListeners();
    return pushed;
  }
}
