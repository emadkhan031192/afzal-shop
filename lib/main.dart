import 'dart:async';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/crash_log.dart';
import 'core/firebase_ready.dart';
import 'core/logic.dart';
import 'core/theme.dart';
import 'data/store.dart';
import 'screens/money.dart';
import 'screens/more.dart';
import 'screens/price_check.dart';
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
    // The font is picked in Settings → Font and lives in the store;
    // the shell syncs it into ShopTheme.fontFamilyNotifier, and this
    // rebuilds the whole app with the chosen family immediately.
    return ValueListenableBuilder<String>(
      valueListenable: ShopTheme.fontFamilyNotifier,
      builder: (_, fontFamily, _) => MaterialApp(
        title: 'Afzal E Services Shop',
        theme: ShopTheme.themeFor(fontFamily),
        home: const AuthGate(),
      ),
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

  /// The shop's own phone number + the Sign Out button can be hidden
  /// from the account area (Settings → profile phone field too). The
  /// flag lives in the shop profile ('hideContact') so it persists;
  /// menu and navigation stay visible always.
  bool get _hideContact => _store.profile['hideContact'] == true;

  Future<void> _toggleHideContact() async {
    _store.profile = {..._store.profile, 'hideContact': !_hideContact};
    await _store.saveProfile();
  }

  /// Keep the app-wide font in step with the store (Settings → Font
  /// writes the store; this pushes it into the notifier MyApp listens
  /// to, so the family changes immediately, everywhere).
  void _syncFont() {
    final font = _store.fontFamily;
    if (ShopTheme.fontFamilyNotifier.value != font) {
      ShopTheme.fontFamilyNotifier.value = font;
    }
  }

  /// Honest sync-status pill: Synced (green) only after a real Firestore
  /// read/write, Offline (orange) in demo / Firebase-not-ready mode,
  /// Failed (red) after a sync error, Saving… (blue) while a write is
  /// still in flight (v1.1.0+9). Tap retries a real Firestore read.
  Widget _syncPill() {
    final status = _store.syncStatus;
    final (label, color, icon) = switch (status) {
      SyncStatus.synced => ('Synced', ShopTheme.green, Icons.cloud_done),
      SyncStatus.offline => ('Offline', ShopTheme.orange, Icons.cloud_off),
      SyncStatus.failed => ('Sync failed', Colors.red, Icons.cloud_off),
      SyncStatus.saving => ('Saving…', Colors.blue, Icons.cloud_upload),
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
    _store.addListener(_syncFont);
    _syncFont();
  }

  @override
  void dispose() {
    _store.removeListener(_syncFont);
    super.dispose();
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
                icon: Icon(
                  _hideContact ? Icons.visibility_off : Icons.visibility,
                ),
                tooltip: _hideContact ? 'Show number' : 'Hide number',
                onPressed: _toggleHideContact,
              ),
              IconButton(
                icon: const Icon(Icons.more_horiz),
                tooltip: 'More — Customers, Cash, Reports, Settings',
                onPressed: () =>
                    pushStorePage(context, _store, MoreHubPage(store: _store)),
              ),
              // Sign Out hides together with the phone number when the
              // user taps the eye toggle — menu and navigation stay.
              if (!widget.demo && !_hideContact)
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
  // Phase 4.1 + v16 port — date filter for the money boxes, the
  // category rows, the chart and the recent invoices. Cash / Load /
  // Online balances stay LIVE; only the dated figures follow this date.
  // The date is a Pakistan date (v16.1c).
  DateTime _date = Ui.nowPk();

  /// This month's UNPAID monthly shop expenses (the amount the
  /// "With expenses" view subtracts). The store returns the total
  /// unpaid amount for the month as a double.
  double _unpaidThisMonth(ShopStore store) =>
      store.unpaidMonthlyShopExpenses(Ui.monthKey());

  /// One-tap print preset (fix 10a): [qty] × the live Services List
  /// price, Cash, Walk-in. A zero price means the rate was never set —
  /// nothing is sold silently.
  Future<void> _quickPrintPreset(
    BuildContext context,
    ShopStore store,
    String serviceName,
    int qty,
  ) async {
    final rate = store.printRateForService(serviceName);
    if (rate <= 0) {
      Ui.snack(
        context,
        'Set the $serviceName price on the Printing tab first.',
      );
      return;
    }
    await store.quickPrint(
      type: serviceName,
      pages: qty,
      amount: rate * qty,
      source: 'Dashboard preset',
    );
    if (context.mounted) {
      Ui.snack(context, '$serviceName ×$qty — ${rs(rate * qty)} added.');
    }
  }

  /// Close Day (fix 10a): snapshots today's close. A second tap the
  /// same day reports that the day is already closed.
  Future<void> _closeDay(BuildContext context, ShopStore store) async {
    final rec = await store.closeDay();
    if (!context.mounted) return;
    Ui.snack(
      context,
      rec == null
          ? 'Today is already closed.'
          : 'Day closed — Cash ${rs((rec['closing'] as num).toDouble())}, '
                'Total ${rs((rec['totalMoney'] as num).toDouble())}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final dateKey = Ui.dateKeyOf(_date);
    final viewExpenses = store.dashboardView == 'expenses';
    // v16 maths: Primary Total = Cash + Load + Online (live).
    // Secondary Total = Primary − unpaid monthly shop expenses.
    // Primary Profit = Earned (before shop expense).
    // Profit after expenses = Earned − Spent.
    final primary = store.totalMoneyNow();
    final secondary = store.secondaryTotal();
    final unpaid = _unpaidThisMonth(store);
    final earned = store.earnedOn(dateKey);
    final spent = store.expensesOn(dateKey);
    final primaryProfit = earned;
    final profitAfter = store.profitOn(dateKey);
    final featuredProfit = viewExpenses ? profitAfter : primaryProfit;
    final (paid: paidCount, total: expenseCount) = store.monthlyPaidCount(
      Ui.monthKey(),
    );
    final cats = store.categoryReport(from: dateKey, to: dateKey);
    final catEarned = {
      for (final e in cats.entries) e.key: e.value['earned'] ?? 0,
    };
    final bestCat = catEarned.entries
        .where((e) => e.value > 0)
        .fold<MapEntry<String, double>?>(null, (best, e) {
          if (best == null || e.value > best.value) return e;
          return best;
        })
        ?.key;
    final udharDue = store
        .col('customers')
        .fold(0.0, (a, c) => a + ((c['balance'] as num?)?.toDouble() ?? 0));
    final pending = store.pendingOrders();
    final low = store.lowStock();
    final recentInvoices =
        List<Map<String, dynamic>>.from(store.col('invoices'))..sort(
          (a, b) => ((b['ts'] as num?) ?? 0).compareTo((a['ts'] as num?) ?? 0),
        );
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
          child: Column(
            children: [
              DateFilterBar(
                dateKey: dateKey,
                onPick: (d) => setState(() => _date = d),
                // v16.1d: the Dashboard label carries the current PKT
                // time next to today's date.
                showTime: true,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ChoiceChip(
                    label: const Text('Current'),
                    selected: !viewExpenses,
                    onSelected: (_) async {
                      await store.setDashboardView('current');
                      setState(() {});
                    },
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('With expenses'),
                    selected: viewExpenses,
                    onSelected: (_) async {
                      await store.setDashboardView('expenses');
                      setState(() {});
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        // Four big actions on top.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: _dashButton(
                  '+ New Sale',
                  ShopTheme.green,
                  Colors.white,
                  () =>
                      pushStorePage(context, store, InvoicePage(store: store)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _dashButton(
                  'Print',
                  ShopTheme.navy,
                  Colors.white,
                  () =>
                      pushStorePage(context, store, PrintingPage(store: store)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _dashButton(
                  'Load',
                  ShopTheme.orange,
                  Colors.white,
                  () => pushStorePage(context, store, LoadPage(store: store)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => pushStorePage(
                    context,
                    store,
                    OnlineAccountsPage(store: store),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('Send'),
                ),
              ),
            ],
          ),
        ),
        // Price Check (v1.1.0+10): scan a product to see its selling
        // price only. After login, on Home — never on the Login screen.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () =>
                  pushStorePage(context, store, PriceCheckPage(store: store)),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('📷 Price Check — scan to see selling price'),
            ),
          ),
        ),
        // Counter speed (web v16.1e fix 10a): one-tap print presets.
        // Prices read live from the Services List; Cash, Walk-in.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Quick Print — one tap',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (label, name, qty) in [
                        ('🖨️ Photocopy ×1', 'Photocopy', 1),
                        ('🖨️ Photocopy ×5', 'Photocopy', 5),
                        ('🖨️ Photocopy ×10', 'Photocopy', 10),
                        ('🎨 Colour ×1', 'Color Printing L', 1),
                        ('🎨 Colour ×5', 'Color Printing L', 5),
                        ('🪪 Passport ×1', 'Passport size photo', 1),
                      ])
                        ActionChip(
                          label: Text(label),
                          onPressed: () =>
                              _quickPrintPreset(context, store, name, qty),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        // Total Money hero — tap for the breakdown.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: InkWell(
            onTap: () => _totalBreakdown(context, store),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [ShopTheme.navy, Color(0xFF3A3757)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    viewExpenses ? 'TOTAL AFTER EXPENSES' : 'PRIMARY TOTAL',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    rs(viewExpenses ? secondary : primary),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    viewExpenses
                        ? 'Rs ${primary.toStringAsFixed(0)} − '
                              'Rs ${unpaid.toStringAsFixed(0)} expenses = '
                              'Rs ${secondary.toStringAsFixed(0)}'
                        : 'Cash + Load + Online',
                    style: const TextStyle(color: Colors.white70),
                  ),
                  if (viewExpenses)
                    const Text(
                      'Primary Total: Cash + Load + Online',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Tap for breakdown',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      Text(
                        viewExpenses
                            ? 'Profit after expenses: ${rs(featuredProfit)}'
                            : 'Primary Profit: ${rs(featuredProfit)}',
                        style: const TextStyle(
                          color: ShopTheme.green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: () => showAddCashDialog(context, store),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Cash'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _closeDay(context, store),
                icon: const Icon(Icons.nightlight_round, size: 18),
                label: const Text('Close Day'),
              ),
            ],
          ),
        ),
        // Pockets — one row each, tappable.
        _pocketRow(
          context,
          store,
          'Cash in Shop',
          store.cashBalance,
          () => pushStorePage(context, store, CashPage(store: store)),
        ),
        _pocketRow(
          context,
          store,
          'Load Balance',
          store.loadTotal(),
          () => pushStorePage(context, store, LoadPage(store: store)),
        ),
        _pocketRow(
          context,
          store,
          'Online Accounts',
          store.onlineTotal(),
          () => pushStorePage(context, store, OnlineAccountsPage(store: store)),
        ),
        // Today: Earned / Spent / both profit lines.
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Ui.isTodayKey(dateKey) ? 'Today' : Ui.displayDate(dateKey),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                _moneyLine('Earned', earned),
                _moneyLine('Spent', spent),
                _moneyLine(
                  'Primary Profit (before shop expense)',
                  primaryProfit,
                  bold: !viewExpenses,
                ),
                _moneyLine(
                  'Profit after expenses',
                  profitAfter,
                  bold: viewExpenses,
                ),
                const Divider(),
                InkWell(
                  onTap: () => pushStorePage(
                    context,
                    store,
                    MonthlyShopExpensesPage(store: store),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Shop expenses this month'),
                        Text(
                          expenseCount == 0
                              ? 'None added'
                              : '$paidCount of $expenseCount paid',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // By category — one line each, best gets the tag.
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'By category',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                ...[
                  ('Sales', 'Sales', (s) => InvoicesPage(store: s)),
                  ('Printing', 'Printing', (s) => PrintingPage(store: s)),
                  (
                    'Services',
                    'Services',
                    (s) => _TabPageWrap(
                      title: 'Services',
                      store: s,
                      child: ServicesScreen(store: s),
                    ),
                  ),
                  ('Load', 'Load', (s) => LoadPage(store: s)),
                  ('Online', 'Online', (s) => OnlinePage(store: s)),
                ].map(
                  (c) => InkWell(
                    onTap: () => pushStorePage(context, store, c.$3(store)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Text(c.$1),
                                if (bestCat == c.$2) ...[
                                  const SizedBox(width: 6),
                                  const Chip(
                                    label: Text(
                                      'Best today',
                                      style: TextStyle(fontSize: 10),
                                    ),
                                    padding: EdgeInsets.zero,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Text(
                            rs(catEarned[c.$2] ?? 0),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // Needs attention.
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Needs attention',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                if (pending == 0 && udharDue <= 0 && low.isEmpty)
                  const Text(
                    'All clear ✓ — nothing pending, no Udhar due, stock OK.',
                  )
                else ...[
                  if (pending > 0)
                    _attentionRow(
                      context,
                      store,
                      'Pending orders: $pending',
                      _TabPageWrap(
                        title: 'Orders',
                        store: store,
                        child: OrdersScreen(store: store),
                      ),
                    ),
                  if (udharDue > 0)
                    _attentionRow(
                      context,
                      store,
                      'Udhar due: ${rs(udharDue)}',
                      CustomersPage(store: store),
                    ),
                  if (low.isNotEmpty)
                    _attentionRow(
                      context,
                      store,
                      'Low stock (${low.length}): ${low.map((p) => p['name']).join(', ')}',
                      _TabPageWrap(
                        title: 'Stock',
                        store: store,
                        child: StockScreen(store: store),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        // Recent — last 5 invoices.
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Recent invoices',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                if (recentInvoices.isEmpty)
                  const Text(
                    'No invoices yet.',
                    style: TextStyle(color: ShopTheme.muted),
                  )
                else
                  ...recentInvoices
                      .take(5)
                      .map(
                        (inv) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(inv['number'] as String? ?? ''),
                          subtitle: Text(
                            '${inv['customer'] ?? 'Walk-in'} · ${inv['date'] ?? ''}',
                          ),
                          trailing: Text(
                            rs((inv['total'] as num?)?.toDouble() ?? 0),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onTap: () => pushStorePage(
                            context,
                            store,
                            InvoicesPage(store: store),
                          ),
                        ),
                      ),
              ],
            ),
          ),
        ),
        // Revenue Overview — last 7 days (bars drawn with rows, no
        // chart package). The Profit series follows the view toggle:
        // Current = Primary Profit (Earned), With expenses = Profit
        // after expenses (Earned − Spent).
        _RevenueChartCard(store: store, viewExpenses: viewExpenses),
        // By Source — today, proportional bars.
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Ui.isTodayKey(dateKey)
                      ? 'By Source — today'
                      : 'By Source — ${Ui.displayDate(dateKey)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                ..._bySourceRows(catEarned),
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

  Widget _dashButton(
    String label,
    Color color,
    Color textColor,
    VoidCallback onTap,
  ) => FilledButton(
    onPressed: onTap,
    style: FilledButton.styleFrom(
      backgroundColor: color,
      foregroundColor: textColor,
      padding: const EdgeInsets.symmetric(vertical: 14),
    ),
    child: Text(label),
  );

  Widget _pocketRow(
    BuildContext context,
    ShopStore store,
    String label,
    double value,
    VoidCallback onTap,
  ) => Card(
    child: ListTile(
      title: Text(label),
      trailing: Text(
        rs(value),
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
      onTap: onTap,
    ),
  );

  Widget _moneyLine(String label, double value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: bold ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
        Text(
          rs(value),
          style: TextStyle(
            fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            color: label.contains('Profit') && value < 0 ? Colors.red : null,
          ),
        ),
      ],
    ),
  );

  Widget _attentionRow(
    BuildContext context,
    ShopStore store,
    String text,
    Widget page,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    leading: const Icon(Icons.warning_amber, color: ShopTheme.orange),
    title: Text(text),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => pushStorePage(context, store, page),
  );

  List<Widget> _bySourceRows(Map<String, double> catEarned) {
    final max = catEarned.values.fold<double>(1, (m, v) => v > m ? v : m);
    return [
      for (final cat in ['Sales', 'Printing', 'Services', 'Load', 'Online'])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              SizedBox(width: 70, child: Text(cat)),
              Expanded(
                child: Container(
                  height: 14,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: ((catEarned[cat] ?? 0) / max).clamp(0, 1),
                    child: Container(
                      decoration: BoxDecoration(
                        color: ShopTheme.navy,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(rs(catEarned[cat] ?? 0)),
            ],
          ),
        ),
    ];
  }

  Future<void> _totalBreakdown(BuildContext context, ShopStore store) {
    final cash = store.cashBalance;
    final load = store.loadTotal();
    final online = store.onlineTotal();
    final total = store.totalMoneyNow();
    final unpaid = _unpaidThisMonth(store);
    final secondary = store.secondaryTotal();
    final (paid: paidCount, total: expenseCount) = store.monthlyPaidCount(
      Ui.monthKey(),
    );
    final body = [
      'Cash in Shop: ${rs(cash)}',
      'Load Balance: ${rs(load)}',
      'Online Accounts: ${rs(online)}',
      'Primary Total: ${rs(total)}',
      expenseCount == 0
          ? 'Shop expenses this month: None added'
          : unpaid > 0
          ? '− Unpaid shop expenses this month ($paidCount of $expenseCount paid): − ${rs(unpaid)}'
          : 'Shop expenses this month: All $expenseCount paid ✅',
      'After shop expenses: ${rs(secondary)}',
    ].join('\n');
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Total Money'),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

/// Wraps a bottom-nav tab screen (Services / Orders / Stock) as a pushed
/// page with an AppBar + back button, so dashboard taps can open it.
class _TabPageWrap extends StatelessWidget {
  const _TabPageWrap({
    required this.title,
    required this.store,
    required this.child,
  });
  final String title;
  final ShopStore store;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: child,
  );
}

/// Revenue Overview — last 7 days. Two bar series per day: Earned
/// (green) and Profit (navy). The Profit series follows the dashboard
/// view toggle: Current = Primary Profit (Earned), With expenses =
/// Profit after expenses (Earned − Spent).
class _RevenueChartCard extends StatelessWidget {
  const _RevenueChartCard({required this.store, required this.viewExpenses});
  final ShopStore store;
  final bool viewExpenses;

  @override
  Widget build(BuildContext context) {
    final days = store.last7DaysRevenue();
    final maxDay = days.fold<double>(1, (m, e) => e.amount > m ? e.amount : m);
    // Per-day profit follows the view, same rule as the dashboard card.
    // Build the 7 day keys (oldest first) to match last7DaysRevenue.
    final now = Ui.nowPk();
    final keys = [
      for (var d = 6; d >= 0; d--)
        Ui.dateKeyOf(now.subtract(Duration(days: d))),
    ];
    final profits = [
      for (final k in keys)
        viewExpenses ? store.profitOn(k) : store.earnedOn(k),
    ];
    final maxProfit = profits.fold<double>(1, (m, v) => v > m ? v : m);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Revenue Overview — last 7 days',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              viewExpenses
                  ? 'Earned (green) · Profit after expenses (navy)'
                  : 'Earned (green) · Primary Profit (navy)',
              style: const TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            ...days.asMap().entries.map(
              (e) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SizedBox(width: 44, child: Text(e.value.label)),
                        Expanded(
                          child: Container(
                            height: 12,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: (e.value.amount / maxDay).clamp(
                                0,
                                1,
                              ),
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
                        Text(rs(e.value.amount)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        const SizedBox(width: 44),
                        Expanded(
                          child: Container(
                            height: 8,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: (profits[e.key] / maxProfit).clamp(
                                0,
                                1,
                              ),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: ShopTheme.navy,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          rs(profits[e.key]),
                          style: const TextStyle(
                            fontSize: 12,
                            color: ShopTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
