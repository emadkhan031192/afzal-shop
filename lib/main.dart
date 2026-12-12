import 'dart:async';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/crash_log.dart';
import 'core/firebase_ready.dart';
import 'core/logic.dart';
import 'core/money.dart';
import 'core/theme.dart';
import 'data/store.dart';
import 'screens/money.dart';
import 'screens/more.dart';
import 'widgets/date_filter.dart';
import 'widgets/store_scope.dart';
import 'screens/orders.dart';
import 'screens/sell.dart';
import 'screens/services.dart';
import 'screens/stock.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Startup safety net: a build/startup failure shows a readable error
  // screen instead of a white/black screen. No plugin (mobile_scanner,
  // share_plus, printing) runs before runApp.
  ErrorWidget.builder = (details) => _StartupErrorApp(
    message:
        'Something went wrong while starting the app.\n\n'
        '${details.exception}',
  );
  FlutterError.onError = (details) {
    FlutterError.dumpErrorToConsole(details);
    CrashLog.record(details.exception, details.stack);
    if (kDebugMode) debugPrintStack(stackTrace: details.stack);
  };
  // Uncaught async errors (e.g. a failed background sync) are recorded
  // for Settings → Diagnostics instead of silently vanishing.
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    CrashLog.record(error, stack);
    return true;
  };
  // LAZY Firebase (Phase 3): runApp FIRST, then attempt Firebase in the
  // background. Startup must not depend on Firebase at all — awaiting the
  // init before the first frame left a blank screen on the user's phone
  // and Android reported "keeps stopping". AuthGate / LoginPage listen to
  // FirebaseReadiness.notifier and light up sign-in if it connects.
  try {
    runApp(const MyApp());
  } catch (e) {
    runApp(_StartupErrorApp(message: 'App failed to start.\n\n$e'));
  }
  // Best-effort Firebase init, unawaited and time-boxed inside
  // ensureInitialized (10 s). Never throws; on failure the app simply
  // runs fully offline and the login page offers Continue Offline.
  unawaited(FirebaseReadiness.ensureInitialized());
}

/// Readable fallback shown when the app cannot start at all.
class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Afzal E Services Shop',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text(
                  'The app could not start. Please close it and try again. '
                  'If it keeps happening, tell the shop — no data is lost, '
                  'everything is stored on this device.',
                ),
                const SizedBox(height: 12),
                Text(message, style: const TextStyle(color: Colors.red)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Afzal E Services Shop',
      theme: ShopTheme.theme,
      home: const AuthGate(),
    );
  }
}

/// Shows Login when signed out, the shop shell when signed in.
///
/// NEVER touches FirebaseAuth while Firebase is not ready — that was the
/// "app not opening on mobile" crash (core/no-app). When Firebase is not
/// ready, the login page is shown directly in offline mode.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuilds when Firebase readiness changes (background init finishing
    // after runApp) — sign-in lights up without a restart. The guard
    // below still never touches FirebaseAuth while not ready.
    return ValueListenableBuilder<bool>(
      valueListenable: FirebaseReadiness.notifier,
      builder: (context, firebaseReady, _) {
        if (!firebaseReady) return const LoginPage();
        return StreamBuilder<User?>(
          stream: FirebaseAuth.instance.authStateChanges(),
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            final target = resolveAuthGateTarget(
              firebaseReady: true,
              signedIn: snap.data != null,
            );
            if (target == AuthGateTarget.shop) {
              final user = snap.data!;
              return ShopShell(uid: user.uid, email: user.email ?? '');
            }
            return const LoginPage();
          },
        );
      },
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  String? _info;
  bool _busy = false;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    // The background Firebase init (started after runApp) may finish while
    // this page is showing — rebuild so the sign-in button lights up.
    FirebaseReadiness.notifier.addListener(_onReadinessChanged);
  }

  void _onReadinessChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    FirebaseReadiness.notifier.removeListener(_onReadinessChanged);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Diagnostics line shown on the login page (never shows a secret).
  String get _firebaseStatus => FirebaseReadiness.ready
      ? 'Firebase: connected — sign-in will sync to the cloud.'
      : 'Firebase: not connected — check internet / appId. '
            'Offline mode works; nothing syncs until you sign in.';

  Future<void> _signIn() async {
    if (!FirebaseReadiness.ready) {
      setState(
        () => _error =
            'Firebase is not connected, so sign-in is unavailable. '
            'Use "Continue Offline" below, or tap "Retry connection".',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
    } on FirebaseAuthException catch (e) {
      setState(() => _error = e.message ?? 'Sign-in failed (${e.code}).');
    } catch (e) {
      setState(() => _error = 'Sign-in failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgotPassword() async {
    // Audit fix (Phase 3): this previously called FirebaseAuth.instance
    // with no readiness check — the button is disabled while offline, but
    // the call itself must never run while Firebase is not ready.
    if (!FirebaseReadiness.ready) {
      setState(
        () => _error =
            'Firebase is not connected, so password reset is unavailable. '
            'Use "Continue Offline" below, or tap "Retry connection".',
      );
      return;
    }
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(
        () => _error =
            'Type your email above first, then tap '
            '"Forgot password?".',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      setState(() => _info = 'Reset link sent to $email — check inbox/spam.');
    } on FirebaseAuthException catch (e) {
      setState(
        () => _error = e.message ?? 'Could not send reset link (${e.code}).',
      );
    } catch (e) {
      setState(() => _error = 'Could not send reset link: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retryConnection() async {
    setState(() {
      _retrying = true;
      _error = null;
      _info = null;
    });
    await FirebaseReadiness.ensureInitialized();
    if (!mounted) return;
    setState(() {
      _retrying = false;
      _info = FirebaseReadiness.ready
          ? 'Firebase connected — you can sign in now.'
          : 'Still not connected — check internet, then try again. '
                'Offline mode still works.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final firebaseReady = FirebaseReadiness.ready;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 32),
            // Brand logo (assets/logo/afzal_e_services_logo.png). Falls
            // back to the plain "A" avatar if the asset is ever missing,
            // so a bad asset can never blank the login screen.
            Image.asset(
              'assets/logo/afzal_e_services_logo.png',
              height: 72,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const CircleAvatar(
                radius: 36,
                backgroundColor: ShopTheme.navy,
                child: Text(
                  'A',
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Afzal E Services',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const Text(
              'Near NADRA, Garhi Kapoora, Kot Doulat Zai, Mardan\n03161185662',
              textAlign: TextAlign.center,
              style: TextStyle(color: ShopTheme.muted),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: firebaseReady
                    ? ShopTheme.green.withValues(alpha: .12)
                    : ShopTheme.orange.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    firebaseReady ? Icons.cloud_done : Icons.cloud_off,
                    color: firebaseReady ? ShopTheme.green : ShopTheme.orange,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _firebaseStatus,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            if (!firebaseReady)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  onPressed: _retrying ? null : _retryConnection,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(_retrying ? 'Retrying…' : 'Retry connection'),
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: Ui.dec('Email'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: Ui.dec('Password'),
              onSubmitted: (_) => _signIn(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            if (_info != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _info!,
                  style: const TextStyle(color: ShopTheme.green),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy || !firebaseReady ? null : _signIn,
              child: _busy
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Sign in'),
            ),
            if (!firebaseReady)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Sign-in is disabled while Firebase is not connected.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ShopTheme.muted, fontSize: 12),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy || !firebaseReady ? null : _forgotPassword,
                child: const Text('Forgot password?'),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Signed in, the shop syncs with Firebase (offline-first: '
              'works without internet and syncs later).',
              textAlign: TextAlign.center,
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const Divider(height: 32),
            FilledButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const ShopShell(demo: true),
                  ),
                );
              },
              child: const Text('Continue Offline'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Offline mode stores data only on this device — nothing syncs '
              'to Firebase. Sign in above to use the real shop.',
              textAlign: TextAlign.center,
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            const Text(
              'v1.1.0',
              textAlign: TextAlign.center,
              style: TextStyle(color: ShopTheme.muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom nav shell: Home, Sell, Stock, Orders, Services.
class ShopShell extends StatefulWidget {
  const ShopShell({super.key, this.uid, this.email = '', this.demo = false});
  final String? uid;
  final String email;
  final bool demo;

  @override
  State<ShopShell> createState() => _ShopShellState();
}

class _ShopShellState extends State<ShopShell> {
  int _tab = 0;
  late final ShopStore _store = ShopStore(
    demo: widget.demo,
    uid: widget.uid,
    firebaseReady: FirebaseReadiness.ready,
  );
  bool _syncRetrying = false;

  /// Honest sync-status pill: Synced (green) only after a real Firestore
  /// read/write, Offline (orange) in demo / Firebase-not-ready mode,
  /// Failed (red) after a sync error. Tap retries a real Firestore read.
  Widget _syncPill() {
    final status = _store.syncStatus;
    final (label, color, icon) = switch (status) {
      SyncStatus.synced => ('Synced', ShopTheme.green, Icons.cloud_done),
      SyncStatus.offline => ('Offline', ShopTheme.orange, Icons.cloud_off),
      SyncStatus.failed => ('Sync failed', Colors.red, Icons.cloud_off),
    };
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: InkWell(
        onTap: _syncRetrying
            ? null
            : () async {
                setState(() => _syncRetrying = true);
                final ok = await _store.retrySync();
                if (!mounted) return;
                setState(() => _syncRetrying = false);
                Ui.snack(
                  context,
                  ok
                      ? 'Sync recovered — data is up to date.'
                      : 'Still offline — nothing syncs yet. Data stays '
                            'on this device.',
                );
              },
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .25),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                _syncRetrying ? 'Retrying…' : label,
                style: const TextStyle(fontSize: 11, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _store.init();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(store: _store),
      SellScreen(store: _store),
      StockScreen(store: _store),
      OrdersScreen(store: _store),
      ServicesScreen(store: _store),
    ];
    return StoreScope(
      store: _store,
      child: ListenableBuilder(
        listenable: _store,
        builder: (ctx, _) => Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                // Logo text is dark navy, so it sits on a small white
                // chip — on the navy's AppBar background it would vanish.
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Image.asset(
                    'assets/logo/afzal_e_services_logo.png',
                    height: 24,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _store.profile['name'] as String? ?? 'Afzal E Services',
                      ),
                      Text(
                        widget.demo
                            ? 'OFFLINE DEMO — local only, not synced'
                            : widget.email,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              _syncPill(),
              IconButton(
                icon: const Icon(Icons.more_horiz),
                tooltip: 'More — Customers, Cash, Reports, Settings',
                onPressed: () =>
                    pushStorePage(context, _store, MoreHubPage(store: _store)),
              ),
              if (!widget.demo)
                IconButton(
                  icon: const Icon(Icons.logout),
                  tooltip: 'Sign out',
                  onPressed: () async {
                    // Guarded: only signed-in (Firebase-ready) shells show
                    // this button, but never touch FirebaseAuth when not ready.
                    if (FirebaseReadiness.ready) {
                      await FirebaseAuth.instance.signOut();
                    }
                  },
                ),
            ],
          ),
          body: _store.loading
              ? const Center(child: CircularProgressIndicator())
              : IndexedStack(index: _tab, children: pages),
          bottomNavigationBar: BottomNavigationBar(
            currentIndex: _tab,
            type: BottomNavigationBarType.fixed,
            selectedItemColor: ShopTheme.green,
            unselectedItemColor: ShopTheme.muted,
            onTap: (i) => setState(() => _tab = i),
            items: const [
              BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
              BottomNavigationBarItem(
                icon: Icon(Icons.point_of_sale),
                label: 'Sell',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.inventory_2),
                label: 'Stock',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.receipt_long),
                label: 'Orders',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.design_services),
                label: 'Services',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Home / Dashboard
// ---------------------------------------------------------------------------

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});
  final ShopStore store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // Phase 4.1 — date filter for the money boxes + revenue card.
  DateTime _date = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final dateKey = Ui.dateKeyOf(_date);
    final revenueLabel = Ui.isTodayKey(dateKey)
        ? 'Today Revenue'
        : 'Revenue — ${Ui.displayDate(dateKey)}';
    final month = store.salesInMonth(Ui.monthKey());
    final online = month.where(
      (s) => s['type'] == 'online' || s['type'] == 'recharge',
    );
    final onlineTurnover = online.fold(
      0.0,
      (a, e) => a + ((e['amount'] as num?)?.toDouble() ?? 0),
    );
    final onlineProfit = online.fold(
      0.0,
      (a, e) => a + ((e['profit'] as num?)?.toDouble() ?? 0),
    );
    final days = store.last7DaysRevenue();
    final maxDay = days.fold<double>(1, (m, e) => e.amount > m ? e.amount : m);
    final shortcuts = [
      ('New Sale (Invoice)', Icons.receipt_long, (s) => InvoicePage(store: s)),
      ('Invoices', Icons.receipt, (s) => InvoicesPage(store: s)),
      ('Load', Icons.phone_android, (s) => LoadPage(store: s)),
      (
        'Online Accounts',
        Icons.account_balance,
        (s) => OnlineAccountsPage(store: s),
      ),
      ('Customers & Khata', Icons.people, (s) => CustomersPage(store: s)),
      ('Cash Register', Icons.point_of_sale, (s) => CashPage(store: s)),
      ('Expenses', Icons.money_off, (s) => ExpensesPage(store: s)),
      ('Vendors', Icons.store, (s) => VendorsPage(store: s)),
      ('Printing', Icons.print, (s) => PrintingPage(store: s)),
      ('Recharge', Icons.phone_android, (s) => RechargePage(store: s)),
      ('Online Txns', Icons.account_balance, (s) => OnlinePage(store: s)),
      ('Reports', Icons.bar_chart, (s) => ReportsPage(store: s)),
      ('Settings', Icons.settings, (s) => SettingsPage(store: s)),
    ];
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: DateFilterBar(
            dateKey: dateKey,
            onPick: (d) => setState(() => _date = d),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.6,
            children: [
              _statCard(revenueLabel, rs(store.revenueOn(dateKey))),
              _statCard('Month Profit', rs(store.monthProfit())),
              _statCard('Pending Orders', store.pendingOrders().toString()),
              _statCard('Low Stock', store.lowStock().length.toString()),
            ],
          ),
        ),
        // Phase 4 — Money boxes. Tap a box for the breakdown.
        _MoneyBoxes(store: store, dateKey: dateKey),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Online / Recharge — this month',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text('Turnover (full sent amount): ${rs(onlineTurnover)}'),
                Text(
                  'Profit (commission only): ${rs(onlineProfit)}',
                  style: const TextStyle(color: ShopTheme.green),
                ),
                const Text(
                  'Turnover and profit are shown separately — only the '
                  'commission is profit.',
                  style: TextStyle(color: ShopTheme.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Last 7 days revenue',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                ...days.map(
                  (d) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        SizedBox(width: 44, child: Text(d.label)),
                        Expanded(
                          child: Container(
                            height: 14,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: (d.amount / maxDay).clamp(0, 1),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: ShopTheme.green,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(rs(d.amount)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Top services this month',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                if (store.topServices().isEmpty)
                  const Text(
                    'No service sales yet this month.',
                    style: TextStyle(color: ShopTheme.muted),
                  )
                else
                  ...store.topServices().map(
                    (s) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [Text(s.name), Text(rs(s.amount))],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'More',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        ...shortcuts.map(
          (s) => ListTile(
            leading: Icon(s.$2),
            title: Text(s.$1),
            trailing: const Icon(Icons.chevron_right),
            // The store travels with the page: pushed routes sit above
            // the shell's StoreScope, so a bare `const Page()` here
            // crashed with a null-check error (2026-12-11).
            onTap: () => pushStorePage(context, store, s.$3(store)),
          ),
        ),
      ],
    );
  }

  Widget _statCard(String label, String value) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, style: const TextStyle(color: ShopTheme.muted)),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    ),
  );
}

/// Phase 4 — Dashboard money boxes: Cash in Shop + Load Balance (total) +
/// Online Accounts total = Total Money, plus Today's Profit (earned −
/// expenses). Tap a box for the breakdown (per online account, per load
/// company). Opening balances default to 0 and are set in Settings.
class _MoneyBoxes extends StatelessWidget {
  const _MoneyBoxes({required this.store, required this.dateKey});
  final ShopStore store;

  /// Selected date ('yyyy-MM-dd'). Cash / Load / Online are LIVE
  /// balances; only the Profit card follows this date (Phase 4.1).
  final String dateKey;

  Future<void> _breakdown(BuildContext context, String title, String body) =>
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );

  Widget _box(String label, String value, VoidCallback onTap) => Expanded(
    child: InkWell(
      onTap: onTap,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: ShopTheme.muted)),
              const SizedBox(height: 4),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cash = store.cashBalance;
    final load = store.loadTotal();
    final online = store.onlineTotal();
    final total = store.totalMoneyNow();
    final profit = store.profitOn(dateKey);
    final profitLabel = Ui.isTodayKey(dateKey)
        ? "Today's Profit (earned − expenses)"
        : 'Profit — ${Ui.displayDate(dateKey)} (earned − expenses)';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Money — tap a box for the breakdown',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _box(
                'Cash in Shop',
                rs(cash),
                () => _breakdown(
                  context,
                  'Cash in Shop',
                  'Cash in shop: ${rs(cash)}\n'
                      'Opening today: ${rs(store.cashOpening)}\n'
                      'Earned ${Ui.displayDate(dateKey)}: '
                      '${rs(store.earnedOn(dateKey))}\n'
                      'Expenses ${Ui.displayDate(dateKey)}: '
                      '${rs(store.expensesOn(dateKey))}',
                ),
              ),
              _box(
                'Load Balance',
                rs(load),
                () => _breakdown(
                  context,
                  'Load Balance — per company',
                  [
                    for (final c in kLoadCompanies)
                      '$c: ${rs(store.loadBalance(c))}',
                    'Total: ${rs(load)}',
                  ].join('\n'),
                ),
              ),
            ],
          ),
          Row(
            children: [
              _box(
                'Online Accounts',
                rs(online),
                () => _breakdown(
                  context,
                  'Online Accounts — per account',
                  [
                    for (final a in store.col('onlineAccounts'))
                      '${a['name']}: ${rs((a['balance'] as num?)?.toDouble() ?? 0)}',
                    'Total: ${rs(online)}',
                  ].join('\n'),
                ),
              ),
              _box(
                'Total Money',
                rs(total),
                () => _breakdown(
                  context,
                  'Total Money',
                  'Cash ${rs(cash)} + Load ${rs(load)} + Online ${rs(online)}'
                      ' = ${rs(total)}',
                ),
              ),
            ],
          ),
          Card(
            color: profit >= 0
                ? ShopTheme.green.withValues(alpha: .12)
                : ShopTheme.orange.withValues(alpha: .12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(profitLabel),
                  Text(
                    rs(profit),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
