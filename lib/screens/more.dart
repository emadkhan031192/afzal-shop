import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/crash_log.dart';
import '../core/logic.dart';
import '../core/money.dart';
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
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Due ${rs(bal)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: bal > 0 ? ShopTheme.orange : ShopTheme.green,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.red,
                          ),
                          tooltip: 'Delete',
                          onPressed: () => confirmDeleteRecord(
                            context,
                            store,
                            'customers',
                            c['id'] as String,
                          ),
                        ),
                      ],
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
    // Shared delete flow: the dialog shows what the delete reverses
    // (invoices/sales stay; only the khata record goes) before anything
    // is removed.
    await confirmDeleteRecord(context, store, 'customers', c['id'] as String);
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
                  await store.setCashOpening(opening);
                },
                child: const Text('Correct cash opening'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => showAddCashDialog(context, store),
                icon: const Icon(Icons.add),
                label: const Text('Add Cash'),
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
    final (paid: paidCount, total: totalCount) = store.monthlyPaidCount(
      Ui.monthKey(),
    );
    final expenses = store.col('expenses');
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Expenses')),
        body: Column(
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.store),
                title: const Text('Shop Expenses — Monthly'),
                subtitle: Text(
                  totalCount == 0
                      ? 'None added yet — tap to add rent, bills, …'
                      : '$paidCount of $totalCount paid this month — tap to open',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => pushStorePage(
                  context,
                  store,
                  MonthlyShopExpensesPage(store: store),
                ),
              ),
            ),
            Expanded(
              child: expenses.isEmpty
                  ? Ui.empty('No expenses recorded yet.')
                  : ListView.builder(
                      itemCount: expenses.length,
                      itemBuilder: (ctx, i) {
                        final e = expenses[i];
                        return ListTile(
                          title: Text(e['desc'] as String? ?? ''),
                          subtitle: Text(
                            '${e['category'] ?? ''} · ${e['date'] ?? ''}'
                            '${(e['pocket'] as String?)?.isNotEmpty == true ? ' · Pocket: ${e['pocket']}' : ''}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(rs((e['amount'] as num?)?.toDouble() ?? 0)),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.red,
                                ),
                                tooltip: 'Delete',
                                onPressed: () => confirmDeleteRecord(
                                  context,
                                  store,
                                  'expenses',
                                  e['id'] as String,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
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
            try {
              await store.addExpensePocket(
                desc: desc,
                amount: amt,
                pocket: pocket,
              );
            } on StateError catch (e) {
              // Not enough in the pocket — the store saved nothing.
              if (context.mounted) Ui.snack(context, e.message);
              return;
            }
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
// Add Cash — cash (or an online account) in, from anywhere: the
// Dashboard Total card and the Cash Register page. Source starts empty,
// Pocket defaults to Cash, Date defaults to today, Note is optional.
// ---------------------------------------------------------------------------

Future<void> showAddCashDialog(BuildContext context, ShopStore store) async {
  final source = TextEditingController();
  final amount = TextEditingController();
  final note = TextEditingController();
  var pocket = 'Cash';
  var date = Ui.nowPk();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('Add Cash'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: source,
                decoration: Ui.dec('Source'),
                autofocus: true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: Ui.dec('Amount (Rs)'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: pocket,
                decoration: Ui.dec('Pocket'),
                items: [
                  const DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                  for (final a in store.col('onlineAccounts'))
                    DropdownMenuItem(
                      value: a['name'] as String,
                      child: Text(a['name'] as String),
                    ),
                ],
                onChanged: (v) => setD(() => pocket = v ?? 'Cash'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text('Date: ${Ui.displayDate(Ui.dateKeyOf(date))}'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: date,
                        firstDate: DateTime(2024),
                        lastDate: Ui.nowPk(),
                      );
                      if (picked != null) setD(() => date = picked);
                    },
                    child: const Text('Pick date'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: note,
                decoration: Ui.dec('Note (optional)'),
              ),
            ],
          ),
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
    ),
  );
  if (ok != true) return;
  final amt = double.tryParse(amount.text) ?? 0;
  if (source.text.trim().isEmpty) {
    if (context.mounted) {
      Ui.snack(context, 'Enter the source — e.g. Personal money.');
    }
    return;
  }
  if (amt <= 0) {
    if (context.mounted) Ui.snack(context, 'Enter an amount above Rs 0.');
    return;
  }
  try {
    await store.addCashIn(
      source: source.text.trim(),
      amount: amt,
      pocket: pocket,
      date: Ui.dateKeyOf(date),
      note: note.text.trim(),
    );
  } on ArgumentError catch (e) {
    if (context.mounted) Ui.snack(context, e.message);
    return;
  }
  if (context.mounted) {
    Ui.snack(context, 'Cash added — $pocket +${rs(amt)}.');
  }
}

// ---------------------------------------------------------------------------
// Shop Expenses — Monthly. The definitions list starts EMPTY — the user
// adds name + amount. Each row shows Paid ✅ + date or ❌ Not Paid for
// the current month, with Mark Paid (pocket picker, Cash default),
// Unmark and delete-definition buttons. Last 3 months below.
// ---------------------------------------------------------------------------

class MonthlyShopExpensesPage extends StatefulWidget {
  const MonthlyShopExpensesPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<MonthlyShopExpensesPage> createState() =>
      _MonthlyShopExpensesPageState();
}

class _MonthlyShopExpensesPageState extends State<MonthlyShopExpensesPage> {
  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final monthKey = Ui.monthKey();
    final defs = store.monthlyShopExpenses;
    final (paid: paidCount, total: totalCount) = store.monthlyPaidCount(
      monthKey,
    );
    // Last 3 months (including this one), newest first.
    final now = Ui.nowPk();
    final months = [
      for (var i = 0; i < 3; i++)
        Ui.monthKey(DateTime(now.year, now.month - i, 1)),
    ];
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Shop Expenses — Monthly')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'This month ($monthKey): $paidCount of $totalCount paid',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Monthly shop expenses (rent, bills, …) are separate from '
              'daily expenses. Marking one Paid takes it from the picked '
              'pocket; the Dashboard "With expenses" view subtracts only '
              'the unpaid ones.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (defs.isEmpty)
              Ui.empty('No monthly shop expenses yet — add one with + below.')
            else
              ...defs.map((e) {
                final id = e['id'] as String? ?? '';
                final name = e['name'] as String? ?? '';
                final amount = (e['amount'] as num?)?.toDouble() ?? 0;
                // Paid state lives on the definition: paid[monthKey] is
                // the expense record id when this month is paid.
                final paidMap = (e['paid'] as Map?) ?? {};
                final isPaid = paidMap[monthKey] is String;
                return ListTile(
                  title: Text(name),
                  subtitle: Text(isPaid ? 'Paid ✅' : '❌ Not Paid'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        rs(amount),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      if (isPaid)
                        TextButton(
                          onPressed: () async {
                            await store.unmarkMonthlyPaid(id, monthKey);
                          },
                          child: const Text('Unmark'),
                        )
                      else
                        TextButton(
                          onPressed: () async {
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
                            try {
                              await store.markMonthlyPaid(id, pocket: pocket);
                            } on StateError catch (e) {
                              // Not enough in the pocket — nothing saved.
                              if (context.mounted) {
                                Ui.snack(context, e.message);
                              }
                              return;
                            }
                            if (context.mounted) {
                              Ui.snack(
                                context,
                                '$name marked Paid — $pocket −${rs(amount)}.',
                              );
                            }
                          },
                          child: const Text('Mark Paid'),
                        ),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.red,
                        ),
                        tooltip: 'Delete',
                        onPressed: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Delete this expense?'),
                              content: Text(
                                'Delete "$name" (${rs(amount)}) permanently? '
                                'Past payment records stay — only this '
                                'definition is removed.\n\nThis cannot be undone.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red,
                                  ),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          );
                          if (ok == true) {
                            await store.removeMonthlyShopExpense(id);
                            if (context.mounted) {
                              Ui.snack(context, 'Deleted — $name.');
                            }
                          }
                        },
                      ),
                    ],
                  ),
                );
              }),
            const Divider(height: 32),
            const Text(
              'Last 3 months',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ...months.map((m) {
              final (paid: p, total: t) = store.monthlyPaidCount(m);
              return ListTile(
                title: Text(m),
                trailing: Text(
                  t == 0 ? 'None added' : '$p of $t paid',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              );
            }),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final name = await Ui.textPrompt(
              context,
              title: 'Add monthly shop expense',
              label: 'Name (e.g. Shop rent)',
            );
            if (name == null || name.isEmpty) return;
            final amount = await Ui.moneyPrompt(
              context,
              title: 'Monthly amount — $name',
            );
            if (amount == null) return;
            await store.addMonthlyShopExpense(name: name, amount: amount);
            if (context.mounted) {
              Ui.snack(context, 'Monthly shop expense added — $name.');
            }
          },
          tooltip: 'Add monthly shop expense',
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
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Balance ${rs((v['balance'] as num?)?.toDouble() ?? 0)}',
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.red,
                          ),
                          tooltip: 'Delete',
                          onPressed: () => confirmDeleteRecord(
                            context,
                            store,
                            'vendors',
                            v['id'] as String,
                          ),
                        ),
                      ],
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

// ---------------------------------------------------------------------------
// Printing — HISTORY ONLY (v16 port). No form, no rate card, no
// Add/Save print button here: prices live in the Services List
// (Printing category) and a new print sale starts from New Sale.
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
  DateTime _date = Ui.nowPk();
  String _q = '';
  String _groupFilter = 'All';

  /// Tap a price to edit it in place: the edit writes the single
  /// Services List price (one price list — the invoice + Print picker
  /// and Quick Sale read the same list). Old bills keep saved totals.
  Future<void> _editPrice(ShopStore store, Map<String, dynamic> s) async {
    final price = await Ui.moneyPrompt(
      context,
      title: 'Price — ${s['name']}',
      initial: (s['price'] as num?)?.toDouble() ?? 0,
    );
    if (price == null) return;
    await store.updateServicePrice(s['id'] as String, price);
    if (mounted) {
      Ui.snack(
        context,
        '${s['name']} is now ${rs(price)} — invoice picker and Quick Sale follow it.',
      );
    }
  }

  /// "Printing price list" card (web v16b part 1): the single Services
  /// List price list, grouped Photo / Colour / Black & White / Other.
  /// Scanning stays OUT of printing everywhere.
  Widget _priceListCard(ShopStore store) {
    final services = store.printingServices();
    const groups = ['Photo', 'Colour', 'B&W', ''];
    String groupLabel(String g) => switch (g) {
      'Photo' => 'Photo',
      'Colour' => 'Colour',
      'B&W' => 'Black & White',
      _ => 'Other printing',
    };
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.print, size: 20),
                SizedBox(width: 8),
                Text(
                  'Printing price list',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ],
            ),
            const Text(
              'Tap a price to edit it — one price list, also used by the '
              'invoice picker and Quick Sale.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            if (services.isEmpty)
              Ui.empty('No printing services yet.')
            else
              for (final group in groups)
                if (services.any(
                  (s) =>
                      store.printGroupOf(s['name'] as String? ?? '') == group,
                )) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 2),
                    child: Text(
                      groupLabel(group),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  for (final s in services.where(
                    (s) =>
                        store.printGroupOf(s['name'] as String? ?? '') == group,
                  ))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(s['name'] as String? ?? ''),
                      trailing: TextButton(
                        onPressed: () => _editPrice(store, s),
                        child: Text(
                          rs((s['price'] as num?)?.toDouble() ?? 0),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final dateKey = Ui.dateKeyOf(_date);
    final allJobs = store.rowsOn('printing', dateKey);
    final total = allJobs.fold(
      0.0,
      (a, j) => a + ((j['amount'] as num?)?.toDouble() ?? 0),
    );
    final pendingCount = allJobs
        .where((j) => (j['status'] as String?) == 'Pending')
        .length;
    final q = _q.toLowerCase();
    final jobs = allJobs.where((j) {
      if (_groupFilter != 'All') {
        final g = store.printGroupOf(
          (j['ptype'] as String?) ?? (j['desc'] as String?) ?? '',
        );
        if (g != _groupFilter) return false;
      }
      if (q.isEmpty) return true;
      final hay =
          '${j['desc'] ?? ''} ${j['customer'] ?? ''} '
                  '${j['ptype'] ?? ''}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
    return StorePage(
      store: store,
      child: Scaffold(
        appBar: AppBar(title: const Text('Printing')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _priceListCard(store),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: DateFilterBar(
                dateKey: dateKey,
                onPick: (d) => setState(() => _date = d),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Printing — ${Ui.isTodayKey(dateKey) ? 'Today' : Ui.displayDate(dateKey)}: '
                '${rs(total)} · ${allJobs.length} jobs · '
                'Pending $pendingCount',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                'Total = Pages × Rate · single/duplex same rate. '
                'Tap a price in the list above to edit it.',
                style: TextStyle(color: ShopTheme.muted, fontSize: 12),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => pushStorePage(
                    context,
                    store,
                    InvoicePage(store: store, startWithPrint: true),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('+ New Print Sale'),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: Ui.dec(
                  'Search printing jobs…',
                  hint: 'Type, customer, or date',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final f in ['All', 'Photo', 'Colour', 'B&W'])
                    ChoiceChip(
                      label: Text(f),
                      selected: _groupFilter == f,
                      onSelected: (_) => setState(() => _groupFilter = f),
                    ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Printing jobs',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (jobs.isEmpty)
              Ui.empty(
                _q.isEmpty && _groupFilter == 'All'
                    ? 'No printing jobs on this date'
                    : 'No printing jobs match this filter on this date.',
              )
            else
              ...jobs.map((j) {
                final linked = (j['kind'] as String?) == 'linked';
                final pending = (j['status'] as String?) == 'Pending';
                final phone = (j['phone'] as String?) ?? '';
                final amount = (j['amount'] as num?)?.toDouble() ?? 0;
                final pages = (j['pages'] as num?)?.toInt() ?? 0;
                final rate = pages > 0 ? amount / pages : 0.0;
                final type =
                    (j['ptype'] as String?) ?? (j['desc'] as String?) ?? '';
                return ListTile(
                  title: Text(j['desc'] as String? ?? ''),
                  subtitle: Text(
                    'Type: $type · Pages: $pages · Rate: ${rs(rate)} · '
                    'Customer: ${(j['customer'] as String?)?.isNotEmpty == true ? j['customer'] : 'Walk-in'} · '
                    'Status: ${j['status'] ?? 'Done'} · ${j['date'] ?? ''}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        rs(amount),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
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
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.red,
                        ),
                        tooltip: 'Delete',
                        onPressed: () => confirmDeleteRecord(
                          context,
                          store,
                          'printing',
                          j['id'] as String,
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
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
  DateTime _date = Ui.nowPk();

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    // Fix 4 — ONE fee store (etRates): Send 10 / Withdraw 20 per
    // Rs 1,000 by default, editable here and in Settings. The legacy
    // money['onlineRates'] map is no longer read anywhere.
    final send = store.etRateFor('send');
    final withdraw = store.etRateFor('withdraw');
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
                            children: [
                              Expanded(child: Text(a['name'] as String? ?? '')),
                              Text(
                                rs((a['balance'] as num?)?.toDouble() ?? 0),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 4),
                              TextButton(
                                onPressed: () async {
                                  final name = a['name'] as String? ?? '';
                                  final v = await Ui.moneyPrompt(
                                    context,
                                    title: 'Set balance — $name',
                                    initial:
                                        (a['balance'] as num?)?.toDouble() ?? 0,
                                  );
                                  if (v == null) return;
                                  await store.setOnlineBalance(name, v);
                                  if (context.mounted) {
                                    Ui.snack(
                                      context,
                                      '$name balance set to ${rs(v)}.',
                                    );
                                  }
                                },
                                child: const Text('Set balance'),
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
                              await store.setEtRates(
                                send: double.tryParse(v) ?? send,
                              );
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
                              await store.setEtRates(
                                withdraw: double.tryParse(v) ?? withdraw,
                              );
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
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Column(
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
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.red,
                        ),
                        tooltip: 'Delete',
                        onPressed: () => confirmDeleteRecord(
                          context,
                          store,
                          'etxns',
                          t['id'] as String,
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
  DateTime _from = Ui.nowPk().subtract(const Duration(days: 30));
  DateTime _to = Ui.nowPk();
  String _customer = '';
  String _payment = '';
  final _customerCtrl = TextEditingController();

  String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void _preset(String name) {
    final now = Ui.nowPk();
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
                      lastDate: Ui.nowPk(),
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
                        lastDate: Ui.nowPk(),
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
                        lastDate: Ui.nowPk(),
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
            // Fix 9 — Revenue vs Turnover split: Revenue = real sales
            // only; Turnover = Load + Online + Cash In moved (ledger).
            _stat('Revenue (real sales)', store.revenueInRange(from, to)),
            _stat('Turnover (money moved)', store.turnoverInRange(from, to)),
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
  // Fix 8 — Clear All safety: the wipe button stays disabled until a
  // backup was exported in this session, or the user ticks the
  // "wipe WITHOUT a backup" box.
  bool _backupDownloaded = false;
  bool _wipeWithoutBackup = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = widget.store ?? _store(context);
    final p = store.profile;
    _name = TextEditingController(text: p['name'] as String? ?? '');
    _address = TextEditingController(text: p['address'] as String? ?? '');
    _phone = TextEditingController(text: p['phone'] as String? ?? '');
    _tagline = TextEditingController(text: p['tagline'] as String? ?? '');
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
            // The shop's own phone number hides here too when the eye
            // toggle in the AppBar is on (profile 'hideContact').
            if (store.profile['hideContact'] == true)
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.visibility_off),
                title: Text('Phone number hidden'),
                subtitle: Text(
                  'Tap the 👁 icon in the top bar to show it again.',
                ),
              )
            else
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
                  ...store.profile,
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
            const Text('Font', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text(
              'Applies app-wide immediately. No font files are bundled, '
              'so Poppins, Syne, Outfit and Inter fall back to the system '
              'font on a device without them — that is expected.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            RadioGroup<String>(
              groupValue: store.fontFamily,
              onChanged: (v) async {
                if (v == null) return;
                await store.setFontFamily(v);
                ShopTheme.fontFamilyNotifier.value = v;
                setState(() {});
              },
              child: Column(
                children: [
                  ...ShopTheme.fontOptions.map(
                    (f) => RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      title: Text(f == 'Poppins' ? 'Poppins (default)' : f),
                      value: f,
                    ),
                  ),
                ],
              ),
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
              'Set balance',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'All balances start at Rs 0 — nothing is invented. Tap a '
              'row to set the cash in the drawer, the load each company '
              'owes you, or an online account balance. These ARE the live '
              'balances until money moves.',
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
                await store.setCashBalance(v);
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
                await store.setCashOpening(v);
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
                  await store.setLoadBalance(c, v);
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
                      final name = a['name'] as String? ?? '';
                      final v = await Ui.moneyPrompt(
                        context,
                        title: 'Set balance — $name',
                        initial: (a['balance'] as num?)?.toDouble() ?? 0,
                      );
                      if (v == null) return;
                      await store.setOnlineBalance(name, v);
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
                // Fix 8 — exporting a backup unlocks the Clear All
                // button below (backup-first gate).
                if (mounted) setState(() => _backupDownloaded = true);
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
                  // Fix 3 — restore returns true only after the push
                  // lands; offline it is saved locally and retried on
                  // the next sign-in.
                  final ok = await store.restoreJson(pasted);
                  if (!mounted) return;
                  Ui.snack(
                    context,
                    ok
                        ? 'Backup restored.'
                        : 'Restore saved locally — will finish when you '
                              'are back online.',
                  );
                } catch (e) {
                  if (mounted) Ui.snack(context, 'Restore failed: $e');
                }
              },
              icon: const Icon(Icons.restore),
              label: const Text('Restore — paste JSON'),
            ),
            const Divider(height: 32),
            const Text(
              'Danger zone',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Clear all deletes every sale, invoice, expense, print job, '
              'load record and online transaction — on this phone AND on '
              'the server — and no snapshot can bring them back. The '
              'built-in Services List (the Printing price list) is kept. '
              'Export a backup first.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            // Fix 8 — backup-first gate: the wipe button stays disabled
            // until a backup was exported above, or the user ticks the
            // "wipe WITHOUT a backup" box.
            CheckboxListTile(
              value: _wipeWithoutBackup,
              onChanged: (v) => setState(() => _wipeWithoutBackup = v ?? false),
              title: const Text(
                'Wipe WITHOUT a backup — I understand everything will '
                'be gone',
              ),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
            ),
            OutlinedButton.icon(
              onPressed: !_backupDownloaded && !_wipeWithoutBackup
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Clear all shop data?'),
                          content: const Text(
                            'This deletes ALL shop data everywhere — '
                            'sales, invoices, expenses, print jobs, load '
                            'and online records — and it cannot be '
                            'undone. Export a backup first if you need '
                            'one.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Clear everything'),
                            ),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      if (!context.mounted) return;
                      // Fix 8 — Firebase password re-auth: while signed
                      // in, the wipe needs the account password typed
                      // again (never stored). Offline (no signed-in
                      // user) there is no server to wipe, so the local
                      // wipe goes ahead after the gate + confirm above.
                      final user = FirebaseAuth.instance.currentUser;
                      if (user != null && user.email != null) {
                        final password = await Ui.textPrompt(
                          context,
                          title: 'Confirm with your password',
                          label: 'Firebase account password',
                          obscure: true,
                        );
                        if (password == null || password.isEmpty) return;
                        try {
                          await user.reauthenticateWithCredential(
                            EmailAuthProvider.credential(
                              email: user.email!,
                              password: password,
                            ),
                          );
                        } on FirebaseAuthException {
                          if (context.mounted) {
                            Ui.snack(
                              context,
                              'Wrong password — nothing was cleared.',
                            );
                          }
                          return;
                        }
                      }
                      final cleared = await store.clearAllShopData();
                      if (!context.mounted) return;
                      if (cleared) {
                        setState(() {
                          _backupDownloaded = false;
                          _wipeWithoutBackup = false;
                        });
                        Ui.snack(context, 'All shop data cleared.');
                      } else {
                        Ui.snack(
                          context,
                          'Clear failed — the server still has your data. '
                          'Try again when you are back online.',
                        );
                      }
                    },
              icon: const Icon(Icons.delete_forever),
              label: const Text('Clear all shop data'),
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
