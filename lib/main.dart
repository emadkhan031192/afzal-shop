import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'core/logic.dart';
import 'core/theme.dart';
import 'data/store.dart';
import 'screens/more.dart';
import 'screens/orders.dart';
import 'screens/sell.dart';
import 'screens/services.dart';
import 'screens/stock.dart';

/// Firebase project afzal-shop-a49ad — initialised in Dart with
/// FirebaseOptions (no google-services.json in the repo).
const _firebaseOptions = FirebaseOptions(
  apiKey: 'AIzaSyADel5UxuxScycBJ6ezJephQev6NSpgdhk',
  authDomain: 'afzal-shop-a49ad.firebaseapp.com',
  projectId: 'afzal-shop-a49ad',
  storageBucket: 'afzal-shop-a49ad.firebasestorage.app',
  messagingSenderId: '707734039881',
  appId: '1:707734039881:web:86451ac01f781624897e98',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: _firebaseOptions);
    // Offline-first: Firestore persistent cache enabled.
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
    );
  } catch (_) {
    // No Firebase (offline / first run without network): the app still
    // opens in offline demo mode; sign-in is retried from the login page.
  }
  runApp(const MyApp());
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
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (ctx, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final user = snap.data;
        if (user == null) return const LoginPage();
        return ShopShell(uid: user.uid, email: user.email ?? '');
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
  bool _busy = false;

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 32),
            const CircleAvatar(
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
            const SizedBox(height: 24),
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
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _signIn,
              child: _busy
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Sign in'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Signed in, the shop syncs with Firebase (offline-first: '
              'works without internet and syncs later).',
              textAlign: TextAlign.center,
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const Divider(height: 32),
            OutlinedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const ShopShell(demo: true),
                  ),
                );
              },
              child: const Text('Continue in offline demo mode'),
            ),
            const Text(
              'Demo mode stores data only on this device — nothing syncs '
              'to Firebase. Sign in above to use the real shop.',
              textAlign: TextAlign.center,
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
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
  late final ShopStore _store = ShopStore(demo: widget.demo, uid: widget.uid);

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
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_store.profile['name'] as String? ?? 'Afzal E Services'),
                Text(
                  widget.demo
                      ? 'OFFLINE DEMO — local only, not synced'
                      : widget.email,
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.more_horiz),
                tooltip: 'More — Customers, Cash, Reports, Settings',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => MoreHubPage(store: _store)),
                ),
              ),
              if (!widget.demo)
                IconButton(
                  icon: const Icon(Icons.logout),
                  tooltip: 'Sign out',
                  onPressed: () async {
                    await FirebaseAuth.instance.signOut();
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

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store});
  final ShopStore store;

  @override
  Widget build(BuildContext context) {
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
      ('Customers & Khata', Icons.people, () => const CustomersPage()),
      ('Cash Register', Icons.point_of_sale, () => const CashPage()),
      ('Expenses', Icons.money_off, () => const ExpensesPage()),
      ('Vendors', Icons.store, () => const VendorsPage()),
      ('Printing', Icons.print, () => const PrintingPage()),
      ('Recharge', Icons.phone_android, () => const RechargePage()),
      ('Online Txns', Icons.account_balance, () => const OnlinePage()),
      ('Reports', Icons.bar_chart, () => const ReportsPage()),
      ('Settings', Icons.settings, () => const SettingsPage()),
    ];
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.6,
            children: [
              _statCard('Today Revenue', rs(store.todayRevenue())),
              _statCard('Month Profit', rs(store.monthProfit())),
              _statCard('Pending Orders', store.pendingOrders().toString()),
              _statCard('Low Stock', store.lowStock().length.toString()),
            ],
          ),
        ),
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
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => s.$3()),
            ),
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
