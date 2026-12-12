import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/crash_log.dart';
import '../core/logic.dart';
import '../core/money.dart';
import '../core/printing_rates.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/date_filter.dart';
import '../widgets/store_scope.dart';
import 'money.dart';

/// "More" hub — the sections that live off the bottom nav: Customers +
/// Khata, Cash Register, Expenses, Vendors, Printing, Recharge, Online
/// Transactions, Reports, Settings.
class MoreHubPage extends StatelessWidget {
  const MoreHubPage({super.key, required this.store});
  final ShopStore store;

  @override
  Widget build(BuildContext context) {
    final items = [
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
      ('Vendors & Ledger', Icons.store, (s) => VendorsPage(store: s)),
      ('Printing', Icons.print, (s) => PrintingPage(store: s)),
      ('Mobile Recharge', Icons.phone_android, (s) => RechargePage(store: s)),
      (
        'Online Transactions',
        Icons.account_balance,
        (s) => OnlinePage(store: s),
      ),
      ('Reports', Icons.bar_chart, (s) => ReportsPage(store: s)),
      ('Settings & Backup', Icons.settings, (s) => SettingsPage(store: s)),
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
            onTap: () => pushStorePage(context, store, page(store)),
          );
        },
      ),
    );
  }
}

/// Base for More pages: rebuilds when the store changes, and installs a
/// [StoreScope] so descendants that read the store from the scope (e.g.
/// LinkCustomerField inside PrintingPage) work even when the page was
/// pushed above the shell's scope.
class StorePage extends StatelessWidget {
  const StorePage({super.key, required this.store, required this.child});
  final ShopStore store;
  final Widget child;

  @override
  Widget build(BuildContext context) => StoreScope(
    store: store,
    child: ListenableBuilder(listenable: store, builder: (_, _) => child),
  );
}

// ---------------------------------------------------------------------------
// Customers + Khata
// ---------------------------------------------------------------------------

class CustomersPage extends StatelessWidget {
  const CustomersPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Customers & Khata')),
        body: store.col('customers').isEmpty
            ? Ui.empty(
                'No customers yet — they are added from a sale, or with + below.',
              )
            : ListView.builder(
                itemCount: store.col('customers').length,
                itemBuilder: (ctx, i) {
                  final c = store.col('customers')[i];
                  final bal = (c['balance'] as num?)?.toDouble() ?? 0;
                  final phone = (c['phone'] as String?) ?? '';
                  return ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.person)),
                    title: Text(c['name'] as String? ?? ''),
                    subtitle: Text(
                      [
                        if (phone.isNotEmpty) phone,
                        if ((c['address'] as String? ?? '').isNotEmpty)
                          c['address'] as String,
                      ].join(' · '),
                    ),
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
        floatingActionButton: FloatingActionButton(
          onPressed: () => _editCustomerDialog(context, store, null),
          tooltip: 'Add customer',
          child: const Icon(Icons.person_add),
        ),
      ),
    );
  }

  /// Add (customer == null) or edit a permanent customer manually,
  /// without making a sale. Saving merges by phone — it never duplicates
  /// an existing customer with the same phone number.
  Future<void> _editCustomerDialog(
    BuildContext context,
    ShopStore store,
    Map<String, dynamic>? customer,
  ) async {
    final name = TextEditingController(
      text: customer?['name'] as String? ?? '',
    );
    final phone = TextEditingController(
      text: customer?['phone'] as String? ?? '',
    );
    final address = TextEditingController(
      text: customer?['address'] as String? ?? '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(customer == null ? 'Add customer' : 'Edit customer'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, decoration: Ui.dec('Name')),
            const SizedBox(height: 8),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: Ui.dec('Phone (03xx…)'),
            ),
            const SizedBox(height: 8),
            TextField(controller: address, decoration: Ui.dec('Address')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    if (customer == null) {
      await store.saveCustomer(
        name: name.text,
        phone: phone.text,
        address: address.text,
      );
    } else {
      // Direct edit (not a sale): overwrite the fields, never add to the
      // balance. Phone changes still merge by phone on the next sale.
      await store.update('customers', customer['id'] as String, {
        'name': name.text.trim(),
        'phone': phone.text.trim(),
        'address': address.text.trim(),
      });
    }
    if (context.mounted) {
      Ui.snack(context, 'Customer saved.');
    }
  }

  Future<void> _deleteCustomer(
    BuildContext context,
    ShopStore store,
    Map<String, dynamic> c,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete customer?'),
        content: Text(
          'Delete ${c['name']} permanently? Their sales stay in Reports, '
          'but the khata balance is lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await store.remove('customers', c['id'] as String);
    }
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
            if ((c['address'] as String? ?? '').isNotEmpty)
              Text('Address: ${c['address']}'),
            if (((c['totalSpent'] as num?)?.toDouble() ?? 0) > 0)
              Text(
                'Total spent: ${rs((c['totalSpent'] as num?)?.toDouble() ?? 0)}'
                ' · Last visit: ${c['lastVisit'] as String? ?? '—'}',
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  pushStorePage(
                    context,
                    store,
                    CustomerProfilePage(
                      customerId: c['id'] as String,
                      store: store,
                    ),
                  );
                },
                icon: const Icon(Icons.person),
                label: const Text('Open full profile (spent, khata, jobs)'),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _editCustomerDialog(context, store, c);
                    },
                    icon: const Icon(Icons.edit, size: 18),
                    label: const Text('Edit'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _deleteCustomer(context, store, c);
                    },
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Delete'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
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
  const CashPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<CashPage> createState() => _CashPageState();
}

class _CashPageState extends State<CashPage> {
  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final today = Ui.todayKey();
    final closed = store
        .col('cashDays')
        .where((d) => d['date'] == today)
        .firstOrNull;
    // Computed from live balances — never typed in by hand, so Buy Load
    // cannot be double-counted (it already moved Cash −Invested and
    // Load +Worth when it was bought).
    final close = cashClose(
      cashStarted: store.cashOpening,
      closingCash: store.cashBalance,
      loadTotal: store.loadTotal(),
      onlineTotal: store.onlineTotal(),
      earnedToday: store.todayEarned(),
      expensesToday: store.todayExpenses(),
    );
    final load = store.loadDaySummary(today);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Cash Register — Close Day')),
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
                  'Day $today is CLOSED — Total Money '
                  '${rs((closed['totalMoney'] as num?)?.toDouble() ?? 0)} '
                  '(Cash ${rs((closed['closing'] as num?)?.toDouble() ?? 0)}). '
                  'Closing cash carries as tomorrow\'s opening. Locked; '
                  'start a new day tomorrow.',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              )
            else ...[
              const Text(
                'Computed from today\'s real sales — no hand typing, so '
                'nothing is double-counted.',
                style: TextStyle(color: ShopTheme.muted),
              ),
              const SizedBox(height: 12),
              _closeRow('Cash started (opening)', close.cashStarted),
              _closeRow('Earned today', close.earnedToday),
              _closeRow('Expenses today', close.expensesToday),
              _closeRow("Today's Profit (earned − expenses)", close.profit),
              const Divider(),
              _closeRow('Closing cash', close.closingCash, bold: true),
              _closeRow('Load balance (all companies)', close.loadTotal),
              _closeRow('Online accounts total', close.onlineTotal),
              _closeRow(
                'TOTAL MONEY (Cash + Load + Online)',
                close.total,
                bold: true,
              ),
              const Divider(),
              const Text(
                'Load today',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              _closeRow('Purchased (invested)', load['purchased'] ?? 0),
              _closeRow('Given', load['given'] ?? 0),
              _closeRow('Deducted', load['deducted'] ?? 0),
              _closeRow('Remaining load', load['remaining'] ?? 0),
              _closeRow('Commission earned', load['commission'] ?? 0),
              const Divider(),
              const Text(
                'Online accounts — now',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              ...store
                  .col('onlineAccounts')
                  .map(
                    (a) => _closeRow(
                      a['name'] as String? ?? '',
                      (a['balance'] as num?)?.toDouble() ?? 0,
                    ),
                  ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  final record = await store.closeDay();
                  if (!mounted) return;
                  Ui.snack(
                    context,
                    record == null
                        ? 'Day already closed.'
                        : 'Day closed — Total Money '
                              '${rs((record['totalMoney'] as num?)?.toDouble() ?? 0)}. '
                              'Closing cash carries as tomorrow\'s opening.',
                  );
                },
                child: const Text('Close Day (save + lock)'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  final opening = await Ui.moneyPrompt(
                    context,
                    title: 'Cash opening (carried from yesterday)',
                    initial: store.cashOpening,
                  );
                  if (opening == null) return;
                  store.money['cashOpening'] = opening;
                  await store.saveProfile();
                },
                child: const Text('Correct cash opening'),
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
                    subtitle: Text(
                      'Profit ${rs((d['profit'] as num?)?.toDouble() ?? 0)}',
                    ),
                    trailing: Text(
                      rs(
                        (d['totalMoney'] as num?)?.toDouble() ??
                            (d['closing'] as num?)?.toDouble() ??
                            0,
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _closeRow(String label, double value, {bool bold = false}) => Padding(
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
          style: bold ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Expenses
// ---------------------------------------------------------------------------

class ExpensesPage extends StatelessWidget {
  const ExpensesPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? _store(context);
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
                      '${e['category'] ?? ''} · ${e['date'] ?? ''}'
                      '${(e['pocket'] as String?)?.isNotEmpty == true ? ' · Pocket: ${e['pocket']}' : ''}',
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
            final pocket = await showDialog<String>(
              context: context,
              builder: (ctx) => SimpleDialog(
                title: const Text('Which pocket pays?'),
                children: [
                  for (final p in [
                    'Cash',
                    ...store
                        .col('onlineAccounts')
                        .map((a) => a['name'] as String),
                  ])
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, p),
                      child: Text(p),
                    ),
                ],
              ),
            );
            if (pocket == null) return;
            await store.addExpensePocket(
              desc: desc,
              amount: amt,
              pocket: pocket,
            );
            if (context.mounted) {
              Ui.snack(context, 'Expense saved — $pocket −${rs(amt)}.');
            }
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
  const VendorsPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? _store(context);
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

class PrintingPage extends StatefulWidget {
  const PrintingPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<PrintingPage> createState() => _PrintingPageState();
}

class _PrintingPageState extends State<PrintingPage> {
  // Phase 4.1 — date filter for the daily summary + jobs list.
  DateTime _date = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final dateKey = Ui.dateKeyOf(_date);
    final card = store.printRateCard;
    final jobs = store.rowsOn('printing', dateKey);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Printing')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: DateFilterBar(
                dateKey: dateKey,
                onPick: (d) => setState(() => _date = d),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Rate card (tap a rate to edit)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '"Large" means a large quantity — 6+ pages — not paper size. '
                'Changing a rate changes future bills only; old bills keep '
                'their saved total.',
                style: TextStyle(color: ShopTheme.muted, fontSize: 12),
              ),
            ),
            // Tiered A4 rates (editable in Settings → Printing Rates too).
            ListTile(
              leading: const Icon(Icons.print),
              title: const Text('B/W A4'),
              subtitle: const Text('Tiered: pages 1–5, then 6+'),
              trailing: Text(
                'Rs ${card.bwTier1.toStringAsFixed(0)} · Rs ${card.bwTier2.toStringAsFixed(0)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () => _editTieredRates(context, store),
            ),
            ListTile(
              leading: const Icon(Icons.print),
              title: const Text('Colour A4'),
              subtitle: const Text('Tiered: pages 1–5, then 6+'),
              trailing: Text(
                'Rs ${card.colourTier1.toStringAsFixed(0)} · Rs ${card.colourTier2.toStringAsFixed(0)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () => _editTieredRates(context, store),
            ),
            ...kPrintTypes
                .where((t) => printKindForType(t) == null)
                .map(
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
            // Phase 4 — daily printing summary: Quick (small) vs Linked.
            Builder(
              builder: (_) {
                final split = printingDaySplit(jobs);
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Printing — ${Ui.displayDate(dateKey)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Quick / small (${split.smallCount} jobs)'),
                            Text(rs(split.smallTotal)),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Linked (${split.linkedCount} jobs)'),
                            Text(rs(split.linkedTotal)),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Total ${Ui.displayDate(dateKey)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              rs(split.smallTotal + split.linkedTotal),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Printing jobs',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (jobs.isEmpty)
              Ui.empty('No printing jobs on this date')
            else
              ...jobs.map((j) {
                final linked = (j['kind'] as String?) == 'linked';
                final pending = (j['status'] as String?) == 'Pending';
                final phone = (j['phone'] as String?) ?? '';
                final amount = (j['amount'] as num?)?.toDouble() ?? 0;
                return ListTile(
                  title: Text(j['desc'] as String? ?? ''),
                  subtitle: Text(
                    [
                      if ((j['source'] as String? ?? '').isNotEmpty)
                        j['source'] as String,
                      if ((j['breakdown'] as String? ?? '').isNotEmpty)
                        j['breakdown'] as String,
                      '${j['customer'] ?? ''} · ${j['date'] ?? ''}'
                          '${linked ? ' · ${pending ? 'Pending' : 'Done'}' : ''}',
                    ].join('\n'),
                  ),
                  isThreeLine: (j['breakdown'] as String? ?? '').isNotEmpty,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(rs(amount)),
                      if (linked && pending)
                        TextButton(
                          onPressed: () async {
                            await store.markPrintDone(j['id'] as String);
                            if (phone.isEmpty) return;
                            if (!context.mounted) return;
                            final uri = Uri.parse(
                              waLink(phone, printReadyMessage(amount: amount)),
                            );
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                          child: const Text('Done + WhatsApp'),
                        ),
                    ],
                  ),
                );
              }),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            await showDialog<void>(
              context: context,
              builder: (ctx) => _PrintJobDialog(store: store),
            );
          },
          tooltip: 'Quick print sale',
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  /// Edit the four tiered A4 rates (B&W 1–5 / 6+, Colour 1–5 / 6+).
  Future<void> _editTieredRates(BuildContext context, ShopStore store) async {
    final card = store.printRateCard;
    final bw1 = TextEditingController(text: card.bwTier1.toStringAsFixed(0));
    final bw2 = TextEditingController(text: card.bwTier2.toStringAsFixed(0));
    final c1 = TextEditingController(text: card.colourTier1.toStringAsFixed(0));
    final c2 = TextEditingController(text: card.colourTier2.toStringAsFixed(0));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Printing rates — A4'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '"Large" = 6+ pages, not paper size.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: bw1,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('B/W — pages 1–5 (Rs/page)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: bw2,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('B/W — pages 6+ (Rs/page)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: c1,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('Colour — pages 1–5 (Rs/page)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: c2,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('Colour — pages 6+ (Rs/page)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    store.printRateCard = PrintRateCard(
      bwTier1: double.tryParse(bw1.text) ?? card.bwTier1,
      bwTier2: double.tryParse(bw2.text) ?? card.bwTier2,
      colourTier1: double.tryParse(c1.text) ?? card.colourTier1,
      colourTier2: double.tryParse(c2.text) ?? card.colourTier2,
    );
    await store.saveProfile();
    if (context.mounted) Ui.snack(context, 'Printing rates saved.');
  }
}

/// Quick print sale dialog: type, pages, "Same rate for all pages" flat
/// switch, source (WhatsApp / Walk-in / USB), live total + breakdown.
/// B/W A4 and Colour A4 are tiered; other types are priced per unit from
/// the legacy rate card. WhatsApp jobs cost at least Rs 20.
class _PrintJobDialog extends StatefulWidget {
  const _PrintJobDialog({required this.store});
  final ShopStore store;

  @override
  State<_PrintJobDialog> createState() => _PrintJobDialogState();
}

class _PrintJobDialogState extends State<_PrintJobDialog> {
  String _type = 'B/W A4';
  int _pages = 1;
  bool _flatRate = false;
  PrintSource _source = PrintSource.walkIn;
  final _pagesCtrl = TextEditingController(text: '1');
  // Phase 4 — Linked Print (big job): name + phone required, Pending →
  // Done with one-tap WhatsApp. Unticked = Quick Print (small / unknown
  // customer): type + pages + amount only, no name.
  bool _linkCustomer = false;
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  String _payment = 'Cash';

  ShopStore get store => widget.store;

  PrintKind? get _kind => printKindForType(_type);

  PrintPrice? get _price {
    final kind = _kind;
    if (kind == null) return null;
    return computePrintPrice(
      kind: kind,
      pages: _pages,
      flatRate: _flatRate,
      rates: store.printRateCard,
      source: _source,
    );
  }

  double get _total {
    final p = _price;
    if (p != null) return p.total;
    // Other types (Photocopy / Photo / Scanning / ID Card): stored rate
    // when set, otherwise the B&W rate — no fixed rate invented.
    return otherPrintRate(
          type: _type,
          storedRates: store.printRates,
          bwTier1: store.printRateCard.bwTier1,
        ) *
        _pages;
  }

  @override
  void dispose() {
    _pagesCtrl.dispose();
    _customer.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final price = _price;
    // Live example on the form (B&W 8 pages): tiered Rs 130, flat Rs 160.
    final example = computePrintPrice(
      kind: PrintKind.bw,
      pages: 8,
      flatRate: false,
      rates: store.printRateCard,
    );
    final exampleFlat = computePrintPrice(
      kind: PrintKind.bw,
      pages: 8,
      flatRate: true,
      rates: store.printRateCard,
    );
    return AlertDialog(
      title: const Text('Quick print sale'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: Ui.dec('Printing type'),
              items: [
                for (final t in kPrintTypes)
                  DropdownMenuItem(value: t, child: Text(t)),
              ],
              onChanged: (v) => setState(() => _type = v ?? 'B/W A4'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _pagesCtrl,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('Pages / Quantity'),
              onChanged: (v) => setState(() => _pages = int.tryParse(v) ?? 0),
            ),
            if (_kind != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Same rate for all pages'),
                subtitle: const Text(
                  'OFF = tiered (first 5 pages at tier 1, rest at tier 2). '
                  'ON = every page at the first-tier rate.',
                ),
                value: _flatRate,
                onChanged: (v) => setState(() => _flatRate = v),
              ),
            DropdownButtonFormField<PrintSource>(
              initialValue: _source,
              decoration: Ui.dec('Source'),
              items: [
                for (final s in PrintSource.values)
                  DropdownMenuItem(value: s, child: Text(s.label)),
              ],
              onChanged: (v) =>
                  setState(() => _source = v ?? PrintSource.walkIn),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Link this customer (big job)'),
              subtitle: const Text(
                'ON = linked print: name + phone required, job stays '
                'Pending until Done (then one-tap WhatsApp). OFF = quick '
                'print: no name, counted in today\'s small total.',
              ),
              value: _linkCustomer,
              onChanged: (v) => setState(() => _linkCustomer = v),
            ),
            if (_linkCustomer) ...[
              LinkCustomerField(nameCtrl: _customer, phoneCtrl: _phone),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _payment,
                decoration: Ui.dec('Payment'),
                items: const [
                  DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                  DropdownMenuItem(
                    value: 'Udhar',
                    child: Text('Udhar (Balance Due up)'),
                  ),
                ],
                onChanged: (v) => setState(() => _payment = v ?? 'Cash'),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: ShopTheme.navy.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total: ${rs(_total)}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (price != null) ...price.lines.map((l) => Text(l)),
                  if (_kind == null)
                    Text(
                      '${rs((store.printRates[_type] as num?)?.toDouble() ?? 0)} × $_pages',
                    ),
                  if (_source == PrintSource.whatsapp)
                    const Text(
                      'Minimum charge Rs 20 per WhatsApp print job.',
                      style: TextStyle(color: ShopTheme.muted, fontSize: 12),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    'Example — B/W 8 pages: tiered ${rs(example.total)} '
                    '(${example.lines.join(', ')}), '
                    'flat ${rs(exampleFlat.total)}.',
                    style: const TextStyle(
                      color: ShopTheme.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _pages <= 0
              ? null
              : () async {
                  final amount = _total;
                  final breakdown = price?.lines.join('  ·  ') ?? '';
                  if (_linkCustomer &&
                      (_customer.text.trim().isEmpty ||
                          _phone.text.trim().isEmpty)) {
                    Ui.snack(
                      context,
                      'Linked print needs a customer name AND phone.',
                    );
                    return;
                  }
                  if (_linkCustomer) {
                    await store.linkedPrint(
                      type: _type,
                      pages: _pages,
                      amount: amount,
                      source: _source.label,
                      flatRate: _flatRate,
                      customer: _customer.text.trim(),
                      phone: _phone.text.trim(),
                      breakdown: breakdown,
                      payment: _payment,
                    );
                  } else {
                    await store.quickPrint(
                      type: _type,
                      pages: _pages,
                      amount: amount,
                      source: _source.label,
                      flatRate: _flatRate,
                      breakdown: breakdown,
                    );
                  }
                  if (context.mounted) {
                    Navigator.pop(context);
                    Ui.snack(
                      context,
                      _linkCustomer
                          ? 'Linked print saved — Pending (Rs ${amount.toStringAsFixed(0)}).'
                          : 'Printing sale saved — ${rs(amount)}.',
                    );
                  }
                },
          child: const Text('Save sale'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Mobile Recharge — packages + bonus
// ---------------------------------------------------------------------------

class RechargePage extends StatelessWidget {
  const RechargePage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? _store(context);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Mobile Recharge')),
        body: ListView(
          children: [
            ListTile(
              leading: const Icon(Icons.phone_android),
              title: const Text('Buy Load / Sell Load (end of day)'),
              subtitle: const Text(
                'Load balances per company, bonus, and the one '
                'end-of-day sale entry.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  pushStorePage(context, store, LoadPage(store: store)),
            ),
            const Divider(),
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
  const OnlinePage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<OnlinePage> createState() => _OnlinePageState();
}

class _OnlinePageState extends State<OnlinePage> {
  // Phase 4.1 — date filter for the transactions history.
  DateTime _date = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    // Phase 4 rates live in money['onlineRates'] (send 10 / withdraw 20
    // per Rs 1,000 by default — same for UBL / Bank of Khyber, editable
    // here and in Settings).
    final rates = Map<String, dynamic>.from(
      (store.money['onlineRates'] as Map?) ?? {'send': 10.0, 'withdraw': 20.0},
    );
    final send = (rates['send'] as num?)?.toDouble() ?? 10;
    final withdraw = (rates['withdraw'] as num?)?.toDouble() ?? 20;
    final dateKey = Ui.dateKeyOf(_date);
    final txns = store.rowsOn('etxns', dateKey);
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Online Transactions')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: DateFilterBar(
                dateKey: dateKey,
                onPick: (d) => setState(() => _date = d),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Account balances',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    ...store
                        .col('onlineAccounts')
                        .map(
                          (a) => Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(a['name'] as String? ?? ''),
                              Text(
                                rs((a['balance'] as num?)?.toDouble() ?? 0),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => pushStorePage(
                          context,
                          store,
                          OnlineAccountsPage(store: store),
                        ),
                        icon: const Icon(Icons.account_balance),
                        label: const Text('Send / Withdraw / Deposit'),
                      ),
                    ),
                    const Text(
                      'Only the linked account ever moves — sending from '
                      'Easypaisa never touches JazzCash, UBL or Bank of '
                      'Khyber.',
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
                              final r = Map<String, dynamic>.from(
                                (store.money['onlineRates'] as Map?) ?? {},
                              );
                              r['send'] = double.tryParse(v) ?? send;
                              store.money['onlineRates'] = r;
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
                              final r = Map<String, dynamic>.from(
                                (store.money['onlineRates'] as Map?) ?? {},
                              );
                              r['withdraw'] = double.tryParse(v) ?? withdraw;
                              store.money['onlineRates'] = r;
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
              Ui.empty(
                'No online transactions on this date — add one from Send / Withdraw / Deposit above.',
              )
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
  const ReportsPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime _from = DateTime.now().subtract(const Duration(days: 30));
  DateTime _to = DateTime.now();
  String _customer = '';
  String _payment = '';
  final _customerCtrl = TextEditingController();

  String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void _preset(String name) {
    final now = DateTime.now();
    setState(() {
      switch (name) {
        case 'Today':
          _from = now;
          _to = now;
        case 'Yesterday':
          _from = now.subtract(const Duration(days: 1));
          _to = _from;
        case 'This Week':
          _from = now.subtract(const Duration(days: 6));
          _to = now;
        case 'This Month':
          _from = DateTime(now.year, now.month, 1);
          _to = now;
      }
    });
  }

  @override
  void dispose() {
    _customerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final from = _key(_from);
    final to = _key(_to);
    final rows = store.col('sales').where((s) {
      final d = (s['date'] as String?) ?? '';
      return d.compareTo(from) >= 0 && d.compareTo(to) <= 0;
    }).toList();
    double sum(String k) =>
        rows.fold(0, (a, e) => a + ((e[k] as num?)?.toDouble() ?? 0));
    // Phase 4 — by category, with the same customer / payment filters.
    final cats = store.categoryReport(
      from: from,
      to: to,
      customer: _customer,
      payment: _payment,
    );
    final earned = {
      for (final e in cats.entries) e.key: e.value['earned'] ?? 0,
    };
    final bestSlowest = bestSlowestCategory(earned);
    final expensesInRange = store
        .col('expenses')
        .where((e) {
          final d = (e['date'] as String?) ?? '';
          return d.compareTo(from) >= 0 && d.compareTo(to) <= 0;
        })
        .fold(0.0, (a, e) => a + ((e['amount'] as num?)?.toDouble() ?? 0));
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Reports')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final p in [
                  'Today',
                  'Yesterday',
                  'This Week',
                  'This Month',
                ])
                  ActionChip(label: Text(p), onPressed: () => _preset(p)),
                // Phase 4.1 — single-date picker: one day's report.
                ActionChip(
                  label: const Text('One day…'),
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: _to,
                      firstDate: DateTime(2024),
                      lastDate: DateTime.now(),
                    );
                    if (d != null) {
                      setState(() {
                        _from = d;
                        _to = d;
                      });
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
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
                    child: Text('From $from'),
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
                    child: Text('To $to'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _customerCtrl,
              decoration: Ui.dec(
                'Filter by customer (name or phone — optional)',
              ),
              onChanged: (v) => setState(() => _customer = v.trim()),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _payment,
              decoration: Ui.dec('Filter by payment'),
              items: const [
                DropdownMenuItem(value: '', child: Text('All payments')),
                DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                DropdownMenuItem(value: 'Udhar', child: Text('Udhar')),
                DropdownMenuItem(value: 'Easypaisa', child: Text('Easypaisa')),
                DropdownMenuItem(value: 'JazzCash', child: Text('JazzCash')),
                DropdownMenuItem(value: 'UBL', child: Text('UBL')),
                DropdownMenuItem(
                  value: 'Bank of Khyber',
                  child: Text('Bank of Khyber'),
                ),
              ],
              onChanged: (v) => setState(() => _payment = v ?? ''),
            ),
            const SizedBox(height: 16),
            _stat('Revenue (turnover)', sum('amount')),
            _stat('Profit (earned)', sum('profit')),
            _stat('Expenses', expensesInRange),
            _stat('Net (profit − expenses)', sum('profit') - expensesInRange),
            _stat('Sales count', rows.length.toDouble(), money: false),
            const SizedBox(height: 12),
            const Text(
              'By category — earned / cash received / udhar given / '
              'commission or fee',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ...cats.entries.map(
              (e) => Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.key,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Earned'),
                          Text(rs(e.value['earned'] ?? 0)),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Cash received'),
                          Text(rs(e.value['cash'] ?? 0)),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Udhar given'),
                          Text(rs(e.value['udhar'] ?? 0)),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Commission / fee earned'),
                          Text(rs(e.value['commission'] ?? 0)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text('Best category: ${bestSlowest.best}'),
            Text('Slowest category: ${bestSlowest.slowest}'),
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
                          text: 'Sales report $from to $to',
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
                          text: 'Sales report $from to $to',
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
  const SettingsPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late TextEditingController _name;
  late TextEditingController _address;
  late TextEditingController _phone;
  late TextEditingController _tagline;
  late TextEditingController _bw1;
  late TextEditingController _bw2;
  late TextEditingController _c1;
  late TextEditingController _c2;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = widget.store ?? _store(context);
    final p = store.profile;
    _name = TextEditingController(text: p['name'] as String? ?? '');
    _address = TextEditingController(text: p['address'] as String? ?? '');
    _phone = TextEditingController(text: p['phone'] as String? ?? '');
    _tagline = TextEditingController(text: p['tagline'] as String? ?? '');
    final card = store.printRateCard;
    _bw1 = TextEditingController(text: card.bwTier1.toStringAsFixed(0));
    _bw2 = TextEditingController(text: card.bwTier2.toStringAsFixed(0));
    _c1 = TextEditingController(text: card.colourTier1.toStringAsFixed(0));
    _c2 = TextEditingController(text: card.colourTier2.toStringAsFixed(0));
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    return StoreScope(
      store: store,
      child: Scaffold(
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
              'Printing Rates — A4 (Rs per page)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              '"Large" means a large quantity — 6+ pages — not paper size. '
              'Changing a rate changes future bills only; old bills keep '
              'their saved total.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _bw1,
                    keyboardType: TextInputType.number,
                    decoration: Ui.dec('B/W — pages 1–5'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _bw2,
                    keyboardType: TextInputType.number,
                    decoration: Ui.dec('B/W — pages 6+'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _c1,
                    keyboardType: TextInputType.number,
                    decoration: Ui.dec('Colour — pages 1–5'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _c2,
                    keyboardType: TextInputType.number,
                    decoration: Ui.dec('Colour — pages 6+'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Example — B/W 8 pages: tiered ${rs(computePrintPrice(kind: PrintKind.bw, pages: 8, flatRate: false, rates: store.printRateCard).total)}, '
              'flat ${rs(computePrintPrice(kind: PrintKind.bw, pages: 8, flatRate: true, rates: store.printRateCard).total)}. '
              'WhatsApp print jobs cost at least Rs 20.',
              style: const TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                final card = store.printRateCard;
                store.printRateCard = PrintRateCard(
                  bwTier1: double.tryParse(_bw1.text) ?? card.bwTier1,
                  bwTier2: double.tryParse(_bw2.text) ?? card.bwTier2,
                  colourTier1: double.tryParse(_c1.text) ?? card.colourTier1,
                  colourTier2: double.tryParse(_c2.text) ?? card.colourTier2,
                );
                await store.saveProfile();
                if (mounted) Ui.snack(context, 'Printing rates saved.');
              },
              child: const Text('Save printing rates'),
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
            const Text(
              'Money — opening balances (set once at the start)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'All openings start at Rs 0 — nothing is invented. These ARE '
              'the live balances until money moves: set the cash in the '
              'drawer, the load each company owes you, and each online '
              'account balance here.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            ListTile(
              title: const Text('Cash in shop now'),
              trailing: Text(
                rs(store.cashBalance),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () async {
                final v = await Ui.moneyPrompt(
                  context,
                  title: 'Cash in shop now',
                  initial: store.cashBalance,
                );
                if (v == null) return;
                store.money['cashBalance'] = v;
                await store.saveProfile();
                setState(() {});
              },
            ),
            ListTile(
              title: const Text('Cash opening (carried from yesterday)'),
              trailing: Text(
                rs(store.cashOpening),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () async {
                final v = await Ui.moneyPrompt(
                  context,
                  title: 'Cash opening',
                  initial: store.cashOpening,
                );
                if (v == null) return;
                store.money['cashOpening'] = v;
                await store.saveProfile();
                setState(() {});
              },
            ),
            ...kLoadCompanies.map(
              (c) => ListTile(
                title: Text('Load balance — $c'),
                trailing: Text(
                  rs(store.loadBalance(c)),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: () async {
                  final v = await Ui.moneyPrompt(
                    context,
                    title: 'Load balance — $c',
                    initial: store.loadBalance(c),
                  );
                  if (v == null) return;
                  final balances = Map<String, dynamic>.from(
                    (store.money['loadBalances'] as Map?) ?? {},
                  );
                  balances[c] = v;
                  store.money['loadBalances'] = balances;
                  await store.saveProfile();
                  setState(() {});
                },
              ),
            ),
            ...store
                .col('onlineAccounts')
                .map(
                  (a) => ListTile(
                    title: Text('Online balance — ${a['name']}'),
                    trailing: Text(
                      rs((a['balance'] as num?)?.toDouble() ?? 0),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onTap: () async {
                      final v = await Ui.moneyPrompt(
                        context,
                        title: 'Online balance — ${a['name']}',
                        initial: (a['balance'] as num?)?.toDouble() ?? 0,
                      );
                      if (v == null) return;
                      await store.update('onlineAccounts', a['id'] as String, {
                        'balance': v,
                        'opening': v,
                      });
                      setState(() {});
                    },
                  ),
                ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Add another online account'),
              onTap: () async {
                final name = await Ui.textPrompt(
                  context,
                  title: 'Add online account',
                  label: 'Account name (e.g. Meezan Bank)',
                );
                if (name == null || name.isEmpty) return;
                await store.addOnlineAccount(name);
                setState(() {});
              },
            ),
            const Divider(height: 32),
            const Text(
              'Money — commission packs (quick-fill only)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text(
              'e.g. Zong 250 → deduct 230, commission 20. The manual daily '
              'total on the Load screen stays primary — packs only fill the '
              'form in one tap.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            ...((store.money['commissionPacks'] as List?) ?? []).map((p) {
              final m = Map<String, dynamic>.from(p as Map);
              return ListTile(
                title: Text(
                  '${m['company']} ${m['pack']} → deduct ${m['deduct']}, '
                  'commission ${(m['pack'] as num? ?? 0) - (m['deduct'] as num? ?? 0)}',
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final packs = List.of(
                      (store.money['commissionPacks'] as List?) ?? [],
                    )..remove(p);
                    store.money['commissionPacks'] = packs;
                    await store.saveProfile();
                    setState(() {});
                  },
                ),
              );
            }),
            OutlinedButton.icon(
              onPressed: () async {
                final company = await showDialog<String>(
                  context: context,
                  builder: (ctx) => SimpleDialog(
                    title: const Text('Company'),
                    children: [
                      for (final c in kLoadCompanies)
                        SimpleDialogOption(
                          onPressed: () => Navigator.pop(ctx, c),
                          child: Text(c),
                        ),
                    ],
                  ),
                );
                if (company == null) return;
                final pack = await Ui.moneyPrompt(
                  context,
                  title: 'Pack amount (e.g. 250)',
                );
                if (pack == null) return;
                final deduct = await Ui.moneyPrompt(
                  context,
                  title: 'Deducted per pack (e.g. 230)',
                );
                if (deduct == null) return;
                final packs = List.of(
                  (store.money['commissionPacks'] as List?) ?? [],
                )..add({'company': company, 'pack': pack, 'deduct': deduct});
                store.money['commissionPacks'] = packs;
                await store.saveProfile();
                setState(() {});
              },
              icon: const Icon(Icons.add),
              label: const Text('Add commission pack'),
            ),
            const Divider(height: 32),
            const Text(
              'Diagnostics — if the app stops',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'App version 1.1.0+2 (Phase 4). If the app ever shows "has '
              'stopped", do NOT reinstall the old files — see below.',
              style: const TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Last error caught by the app: '
                      '${CrashLog.lastError ?? 'none — the app has not caught an error since it opened.'}',
                    ),
                    if (CrashLog.lastErrorAt != null)
                      Text('At: ${CrashLog.lastErrorAt}'),
                    const SizedBox(height: 8),
                    const Text(
                      'If the app stops on launch (before the logo / Login '
                      'ever appears), the crash happens before the app can '
                      'record anything. In that case send back:\n'
                      '1. The exact dialog text ("has stopped" / "keeps stopping").\n'
                      '2. Whether the Afzal logo or Login screen ever appeared.\n'
                      '3. Settings → Apps → Afzal E Services Shop → App info: '
                      'version number, and Storage (app size).\n'
                      '4. Which APK file was installed (exact name + size in MB).\n'
                      'Install ONLY the Phase 4 arm64 APK from the CI run for '
                      'this build — never the old 189 MB universal APK or any '
                      '107 MB file.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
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
      ),
    );
  }
}

/// The More pages are pushed without the store in scope, so they read it
/// from the nearest [StoreScope] ancestor (installed by the app shell).
ShopStore _store(BuildContext context) => storeOf(context);
