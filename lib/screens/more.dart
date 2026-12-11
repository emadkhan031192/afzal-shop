import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';

/// "More" hub — the sections that live off the bottom nav: Customers +
/// Khata, Cash Register, Expenses, Vendors, Printing, Recharge, Online
/// Transactions, Reports, Settings.
class MoreHubPage extends StatelessWidget {
  const MoreHubPage({super.key, required this.store});
  final ShopStore store;

  @override
  Widget build(BuildContext context) {
    final items = [
      ('Customers & Khata', Icons.people, () => const CustomersPage()),
      ('Cash Register', Icons.point_of_sale, () => const CashPage()),
      ('Expenses', Icons.money_off, () => const ExpensesPage()),
      ('Vendors & Ledger', Icons.store, () => const VendorsPage()),
      ('Printing', Icons.print, () => const PrintingPage()),
      ('Mobile Recharge', Icons.phone_android, () => const RechargePage()),
      ('Online Transactions', Icons.account_balance, () => const OnlinePage()),
      ('Reports', Icons.bar_chart, () => const ReportsPage()),
      ('Settings & Backup', Icons.settings, () => const SettingsPage()),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView.builder(
        itemCount: items.length,
        itemBuilder: (ctx, i) {
          final (title, icon, page) = items[i];
          return ListTile(
            leading: Icon(icon),
            title: Text(title),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => page()),
            ),
          );
        },
      ),
    );
  }
}

/// Base for More pages: rebuilds when the store changes.
class StorePage extends StatelessWidget {
  const StorePage({super.key, required this.store, required this.child});
  final ShopStore store;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: store, builder: (_, _) => child);
}

// ---------------------------------------------------------------------------
// Customers + Khata
// ---------------------------------------------------------------------------

class CustomersPage extends StatelessWidget {
  const CustomersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Customers & Khata')),
        body: store.col('customers').isEmpty
            ? Ui.empty('No customers yet — they are added from a sale.')
            : ListView.builder(
                itemCount: store.col('customers').length,
                itemBuilder: (ctx, i) {
                  final c = store.col('customers')[i];
                  final bal = (c['balance'] as num?)?.toDouble() ?? 0;
                  final phone = (c['phone'] as String?) ?? '';
                  return ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.person)),
                    title: Text(c['name'] as String? ?? ''),
                    subtitle: Text(phone),
                    trailing: Text(
                      'Due ${rs(bal)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: bal > 0 ? ShopTheme.orange : ShopTheme.green,
                      ),
                    ),
                    onTap: () => _customerSheet(context, store, c),
                  );
                },
              ),
      ),
    );
  }

  Future<void> _customerSheet(
    BuildContext context,
    ShopStore store,
    Map<String, dynamic> c,
  ) async {
    final bal = (c['balance'] as num?)?.toDouble() ?? 0;
    final phone = (c['phone'] as String?) ?? '';
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              c['name'] as String? ?? '',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text('Balance due: ${rs(bal)}'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: bal <= 0
                        ? null
                        : () async {
                            final amt = await Ui.moneyPrompt(
                              ctx,
                              title: 'Collect payment',
                              initial: bal,
                            );
                            if (amt == null) return;
                            await store.update('customers', c['id'] as String, {
                              'balance': (bal - amt).clamp(0, double.infinity),
                            });
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                    child: const Text('Collect payment'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: phone.isEmpty
                        ? null
                        : () async {
                            final uri = Uri.parse(
                              waLink(
                                phone,
                                'Assalam-o-Alaikum ${c['name']}! Aap ka ${rs(bal)} '
                                'balance baaqi hai — Afzal E Services, Mardan.',
                              ),
                            );
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                    icon: const Icon(Icons.message),
                    label: const Text('WhatsApp reminder'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Cash Register — Close Day SAVES a cashDays/{date} record and locks the day.
// ---------------------------------------------------------------------------

class CashPage extends StatefulWidget {
  const CashPage({super.key});

  @override
  State<CashPage> createState() => _CashPageState();
}

class _CashPageState extends State<CashPage> {
  final _opening = TextEditingController();
  final _income = TextEditingController();
  final _expense = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    final today = Ui.todayKey();
    final closed = store
        .col('cashDays')
        .where((d) => d['date'] == today)
        .firstOrNull;
    final opening = double.tryParse(_opening.text) ?? 0;
    final income = double.tryParse(_income.text) ?? 0;
    final expense = double.tryParse(_expense.text) ?? 0;
    final closing = closingAmount(
      opening: opening,
      income: income,
      expenses: expense,
    );
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Cash Register')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (closed != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShopTheme.green.withValues(alpha: .15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Day $today is CLOSED — closing ${rs((closed['closing'] as num?)?.toDouble() ?? 0)}. '
                  'Locked; start a new day tomorrow.',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              )
            else ...[
              TextField(
                controller: _opening,
                keyboardType: TextInputType.number,
                decoration: Ui.dec('Opening cash Rs'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _income,
                keyboardType: TextInputType.number,
                decoration: Ui.dec('Income today Rs'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _expense,
                keyboardType: TextInputType.number,
                decoration: Ui.dec('Expenses today Rs'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              Text(
                'Closing: ${rs(closing)}',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  await store.add('cashDays', {
                    'id': today,
                    'date': today,
                    'opening': opening,
                    'income': income,
                    'expenses': expense,
                    'closing': closing,
                    'locked': true,
                    'ts': DateTime.now().millisecondsSinceEpoch,
                  });
                  if (mounted) {
                    Ui.snack(context, 'Day closed and saved — ${rs(closing)}.');
                  }
                },
                child: const Text('Close Day (save + lock)'),
              ),
            ],
            const Divider(height: 32),
            const Text(
              'Past closed days',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ...store
                .col('cashDays')
                .map(
                  (d) => ListTile(
                    title: Text(d['date'] as String? ?? ''),
                    trailing: Text(rs((d['closing'] as num?)?.toDouble() ?? 0)),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Expenses
// ---------------------------------------------------------------------------

class ExpensesPage extends StatelessWidget {
  const ExpensesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Expenses')),
        body: store.col('expenses').isEmpty
            ? Ui.empty('No expenses recorded yet.')
            : ListView.builder(
                itemCount: store.col('expenses').length,
                itemBuilder: (ctx, i) {
                  final e = store.col('expenses')[i];
                  return ListTile(
                    title: Text(e['desc'] as String? ?? ''),
                    subtitle: Text(
                      '${e['category'] ?? ''} · ${e['date'] ?? ''}',
                    ),
                    trailing: Text(rs((e['amount'] as num?)?.toDouble() ?? 0)),
                  );
                },
              ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final desc = await Ui.textPrompt(
              context,
              title: 'Expense',
              label: 'What was it for?',
            );
            if (desc == null || desc.isEmpty) return;
            final amt = await Ui.moneyPrompt(context, title: 'Amount — $desc');
            if (amt == null) return;
            await store.add('expenses', {
              'desc': desc,
              'category': 'General',
              'amount': amt,
              'date': Ui.todayKey(),
              'ts': DateTime.now().millisecondsSinceEpoch,
            });
          },
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Vendors + ledger
// ---------------------------------------------------------------------------

class VendorsPage extends StatelessWidget {
  const VendorsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Vendors & Ledger')),
        body: store.col('vendors').isEmpty
            ? Ui.empty('No vendors yet.')
            : ListView.builder(
                itemCount: store.col('vendors').length,
                itemBuilder: (ctx, i) {
                  final v = store.col('vendors')[i];
                  return ListTile(
                    leading: const Icon(Icons.store),
                    title: Text(v['name'] as String? ?? ''),
                    subtitle: Text(v['phone'] as String? ?? ''),
                    trailing: Text(
                      'Balance ${rs((v['balance'] as num?)?.toDouble() ?? 0)}',
                    ),
                    onTap: () async {
                      final amt = await Ui.moneyPrompt(
                        context,
                        title: 'Payment to ${v['name']}',
                      );
                      if (amt == null) return;
                      await store.update('vendors', v['id'] as String, {
                        'balance':
                            ((v['balance'] as num?)?.toDouble() ?? 0) - amt,
                      });
                    },
                  );
                },
              ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final name = await Ui.textPrompt(
              context,
              title: 'Add vendor',
              label: 'Vendor name',
            );
            if (name == null || name.isEmpty) return;
            await store.add('vendors', {
              'name': name,
              'phone': '',
              'balance': 0.0,
              'date': Ui.todayKey(),
            });
          },
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Printing — editable rate card + quick sale + jobs list
// ---------------------------------------------------------------------------

class PrintingPage extends StatelessWidget {
  const PrintingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Printing')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Rate card (tap a rate to edit)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ...kPrintTypes.map(
              (t) => ListTile(
                leading: const Icon(Icons.print),
                title: Text(t),
                trailing: Text(
                  rs((store.printRates[t] as num?)?.toDouble() ?? 0),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: () async {
                  final rate = await Ui.moneyPrompt(
                    context,
                    title: 'Rate — $t',
                    initial: (store.printRates[t] as num?)?.toDouble() ?? 0,
                  );
                  if (rate == null) return;
                  store.printRates[t] = rate;
                  await store.saveProfile();
                },
              ),
            ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Printing jobs',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ...store
                .col('printing')
                .map(
                  (j) => ListTile(
                    title: Text(j['desc'] as String? ?? ''),
                    subtitle: Text(
                      '${j['customer'] ?? ''} · ${j['date'] ?? ''}',
                    ),
                    trailing: Text(rs((j['amount'] as num?)?.toDouble() ?? 0)),
                  ),
                ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final type = await showDialog<String>(
              context: context,
              builder: (ctx) => SimpleDialog(
                title: const Text('Quick print sale'),
                children: [
                  for (final t in kPrintTypes)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, t),
                      child: Text(t),
                    ),
                ],
              ),
            );
            if (type == null) return;
            final qty = await Ui.moneyPrompt(
              context,
              title: 'Quantity — $type',
              initial: 1,
            );
            if (qty == null) return;
            final rate = (store.printRates[type] as num?)?.toDouble() ?? 0;
            final amount = rate * qty.toInt();
            await store.createSale({
              'type': 'printing',
              'desc': type,
              'customer': '',
              'phone': '',
              'amount': amount,
              'profit': amount,
              'qty': qty.toInt(),
              'date': Ui.todayKey(),
              'ts': DateTime.now().millisecondsSinceEpoch,
            });
            await store.add('printing', {
              'ptype': type,
              'desc': '$type × ${qty.toInt()}',
              'customer': '',
              'amount': amount,
              'date': Ui.todayKey(),
              'ts': DateTime.now().millisecondsSinceEpoch,
            });
            if (context.mounted) Ui.snack(context, 'Printing sale saved.');
          },
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Mobile Recharge — packages + bonus
// ---------------------------------------------------------------------------

class RechargePage extends StatelessWidget {
  const RechargePage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Mobile Recharge')),
        body: ListView(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Packages (company · amount · bonus)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (store.col('rechargePkgs').isEmpty)
              Ui.empty('No packages yet — add one with + below.')
            else
              ...store
                  .col('rechargePkgs')
                  .map(
                    (p) => ListTile(
                      leading: const Icon(Icons.phone_android),
                      title: Text('${p['company'] ?? ''} — ${p['name'] ?? ''}'),
                      subtitle: Text('Bonus: ${p['bonus'] ?? ''}'),
                      trailing: Text(
                        rs((p['amount'] as num?)?.toDouble() ?? 0),
                      ),
                    ),
                  ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final company = await showDialog<String>(
              context: context,
              builder: (ctx) => SimpleDialog(
                title: const Text('Company'),
                children: [
                  for (final c in ['Jazz', 'Telenor', 'Zong', 'Ufone'])
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, c),
                      child: Text(c),
                    ),
                ],
              ),
            );
            if (company == null) return;
            final name = await Ui.textPrompt(
              context,
              title: 'Package name',
              label: 'e.g. Monthly Bundle',
            );
            if (name == null || name.isEmpty) return;
            final amount = await Ui.moneyPrompt(
              context,
              title: 'Package price Rs',
            );
            if (amount == null) return;
            final bonus = await Ui.textPrompt(
              context,
              title: 'Bonus (optional)',
              label: 'e.g. 5GB extra',
            );
            await store.add('rechargePkgs', {
              'company': company,
              'name': name,
              'amount': amount,
              'bonus': bonus ?? '',
              'date': Ui.todayKey(),
            });
          },
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Online Transactions — per-provider commission settings
// ---------------------------------------------------------------------------

class OnlinePage extends StatefulWidget {
  const OnlinePage({super.key});

  @override
  State<OnlinePage> createState() => _OnlinePageState();
}

class _OnlinePageState extends State<OnlinePage> {
  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    final send = (store.etRates['send'] as num?)?.toDouble() ?? 10;
    final withdraw = (store.etRates['withdraw'] as num?)?.toDouble() ?? 20;
    final txns = store.col('etxns');
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Online Transactions')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Commission settings (per Rs 1,000)',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            keyboardType: TextInputType.number,
                            decoration: Ui.dec('Send — Rs per 1000'),
                            controller: TextEditingController(
                              text: send.toStringAsFixed(0),
                            ),
                            onSubmitted: (v) async {
                              store.etRates['send'] =
                                  double.tryParse(v) ?? send;
                              await store.saveProfile();
                              setState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            keyboardType: TextInputType.number,
                            decoration: Ui.dec('Withdraw — Rs per 1000'),
                            controller: TextEditingController(
                              text: withdraw.toStringAsFixed(0),
                            ),
                            onSubmitted: (v) async {
                              store.etRates['withdraw'] =
                                  double.tryParse(v) ?? withdraw;
                              await store.saveProfile();
                              setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'e.g. Rs 5,000 send → Rs ${(5000 / 1000 * send).toStringAsFixed(0)} earned; '
                      'Rs 5,000 withdraw → Rs ${(5000 / 1000 * withdraw).toStringAsFixed(0)} earned.',
                      style: const TextStyle(color: ShopTheme.muted),
                    ),
                  ],
                ),
              ),
            ),
            if (txns.isEmpty)
              Ui.empty('No online transactions yet — add one from Sell.')
            else
              ...txns.map(
                (t) => ListTile(
                  leading: const Icon(Icons.account_balance),
                  title: Text('${t['provider'] ?? ''} ${t['type'] ?? ''}'),
                  subtitle: Text('${t['customer'] ?? ''} · ${t['date'] ?? ''}'),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(rs((t['amount'] as num?)?.toDouble() ?? 0)),
                      Text(
                        'Profit ${rs((t['commission'] as num?)?.toDouble() ?? 0)}',
                        style: const TextStyle(
                          color: ShopTheme.green,
                          fontSize: 12,
                        ),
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

// ---------------------------------------------------------------------------
// Reports — date range, revenue vs profit, by source, export JSON/CSV
// ---------------------------------------------------------------------------

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime _from = DateTime.now().subtract(const Duration(days: 30));
  DateTime _to = DateTime.now();

  String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    final rows = store.col('sales').where((s) {
      final d = (s['date'] as String?) ?? '';
      return d.compareTo(_key(_from)) >= 0 && d.compareTo(_key(_to)) <= 0;
    }).toList();
    double sum(String k) =>
        rows.fold(0, (a, e) => a + ((e[k] as num?)?.toDouble() ?? 0));
    final bySource = <String, double>{};
    for (final r in rows) {
      final k = (r['type'] as String?) ?? 'other';
      bySource[k] =
          (bySource[k] ?? 0) + ((r['amount'] as num?)?.toDouble() ?? 0);
    }
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Reports')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _from,
                        firstDate: DateTime(2024),
                        lastDate: DateTime.now(),
                      );
                      if (d != null) setState(() => _from = d);
                    },
                    child: Text('From ${_key(_from)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _to,
                        firstDate: _from,
                        lastDate: DateTime.now(),
                      );
                      if (d != null) setState(() => _to = d);
                    },
                    child: Text('To ${_key(_to)}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _stat('Revenue (turnover)', sum('amount')),
            _stat('Profit', sum('profit')),
            _stat('Sales count', rows.length.toDouble(), money: false),
            const SizedBox(height: 12),
            const Text(
              'By source',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ...bySource.entries.map(
              (e) => ListTile(title: Text(e.key), trailing: Text(rs(e.value))),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      final json = const JsonEncoder.withIndent('  ')
                          .convert(rows);
                      await SharePlus.instance.share(
                        ShareParams(
                          files: [
                            XFile.fromData(
                              utf8.encode(json),
                              name: 'report.json',
                              mimeType: 'application/json',
                            ),
                          ],
                          text: 'Sales report ${_key(_from)} to ${_key(_to)}',
                        ),
                      );
                    },
                    icon: const Icon(Icons.share),
                    label: const Text('Export JSON'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final buf = StringBuffer(
                        'date,type,desc,customer,amount,profit\n',
                      );
                      for (final r in rows) {
                        buf.writeln(
                          '${r['date']},${r['type']},"${r['desc']}",'
                          '"${r['customer']}",${r['amount']},${r['profit']}',
                        );
                      }
                      await SharePlus.instance.share(
                        ShareParams(
                          files: [
                            XFile.fromData(
                              utf8.encode(buf.toString()),
                              name: 'report.csv',
                              mimeType: 'text/csv',
                            ),
                          ],
                          text: 'Sales report ${_key(_from)} to ${_key(_to)}',
                        ),
                      );
                    },
                    icon: const Icon(Icons.share),
                    label: const Text('Export CSV'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, double value, {bool money = true}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label),
        Text(
          money ? rs(value) : value.toStringAsFixed(0),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Settings — shop profile, thank-you template, backup export / restore
// ---------------------------------------------------------------------------

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late TextEditingController _name;
  late TextEditingController _address;
  late TextEditingController _phone;
  late TextEditingController _tagline;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = _store(context).profile;
    _name = TextEditingController(text: p['name'] as String? ?? '');
    _address = TextEditingController(text: p['address'] as String? ?? '');
    _phone = TextEditingController(text: p['phone'] as String? ?? '');
    _tagline = TextEditingController(text: p['tagline'] as String? ?? '');
  }

  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Backup')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Shop profile (shown on invoices & Thank You cards)',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          TextField(controller: _name, decoration: Ui.dec('Shop name')),
          const SizedBox(height: 8),
          TextField(controller: _address, decoration: Ui.dec('Address')),
          const SizedBox(height: 8),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: Ui.dec('Phone'),
          ),
          const SizedBox(height: 8),
          TextField(controller: _tagline, decoration: Ui.dec('Tagline')),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              store.profile = {
                'name': _name.text.trim(),
                'address': _address.text.trim(),
                'phone': _phone.text.trim(),
                'tagline': _tagline.text.trim(),
              };
              await store.saveProfile();
              if (mounted) Ui.snack(context, 'Shop profile saved.');
            },
            child: const Text('Save profile'),
          ),
          const Divider(height: 32),
          const Text(
            'Default Thank You card template',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final t in ['classic', 'minimal', 'gold'])
                ChoiceChip(
                  label: Text(t),
                  selected: store.thankYouTemplate == t,
                  onSelected: (_) async {
                    store.thankYouTemplate = t;
                    await store.saveProfile();
                    setState(() {});
                  },
                ),
            ],
          ),
          const Divider(height: 32),
          const Text('Backup', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () async {
              await SharePlus.instance.share(
                ShareParams(
                  files: [
                    XFile.fromData(
                      utf8.encode(store.exportJson()),
                      name: 'afzal-shop-backup.json',
                      mimeType: 'application/json',
                    ),
                  ],
                  text: 'Afzal E Services Shop backup',
                ),
              );
            },
            icon: const Icon(Icons.backup),
            label: const Text('Backup — Export JSON'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final pasted = await Ui.textPrompt(
                context,
                title: 'Restore backup',
                label: 'Paste backup JSON here',
              );
              if (pasted == null || pasted.isEmpty) return;
              try {
                await store.restoreJson(pasted);
                if (mounted) Ui.snack(context, 'Backup restored.');
              } catch (e) {
                if (mounted) Ui.snack(context, 'Restore failed: $e');
              }
            },
            icon: const Icon(Icons.restore),
            label: const Text('Restore — paste JSON'),
          ),
        ],
      ),
    );
  }
}

/// The More pages are pushed without the store in scope, so they read it
/// from the nearest [StoreScope] ancestor (installed by the app shell).
ShopStore _store(BuildContext context) => StoreScope.of(context).store;

/// Inherited holder for the [ShopStore] so pushed pages can find it.
class StoreScope extends InheritedWidget {
  const StoreScope({super.key, required this.store, required super.child});
  final ShopStore store;

  static StoreScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StoreScope>()!;

  @override
  bool updateShouldNotify(StoreScope oldWidget) => store != oldWidget.store;
}
