import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/logic.dart';
import '../core/money.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/date_filter.dart';
import '../widgets/store_scope.dart';
import '../widgets/thank_you.dart';
import 'more.dart' show OnlinePage;
import 'sell.dart' show ScanPage;

ShopStore _store(BuildContext context) => storeOf(context);

/// "Link this customer" field: type 2+ letters, tap a saved customer to
/// auto-fill name + phone. Optional everywhere — never forced.
class LinkCustomerField extends StatefulWidget {
  const LinkCustomerField({
    super.key,
    required this.nameCtrl,
    required this.phoneCtrl,
    this.label = 'Link this customer (optional)',
  });
  final TextEditingController nameCtrl;
  final TextEditingController phoneCtrl;
  final String label;

  @override
  State<LinkCustomerField> createState() => _LinkCustomerFieldState();
}

class _LinkCustomerFieldState extends State<LinkCustomerField> {
  @override
  Widget build(BuildContext context) {
    final store = _store(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: widget.nameCtrl,
          decoration: Ui.dec(
            widget.label,
            hint: 'Type 2+ letters — saved customers appear below',
          ),
          onChanged: (_) => setState(() {}),
        ),
        if (widget.nameCtrl.text.trim().length >= 2)
          ...store
              .findCustomers(widget.nameCtrl.text)
              .take(5)
              .map(
                (c) => Card(
                  margin: const EdgeInsets.only(top: 4),
                  child: ListTile(
                    leading: const Icon(Icons.person),
                    title: Text(c['name'] as String? ?? ''),
                    subtitle: Text(
                      '${c['phone'] as String? ?? ''} · Due '
                      '${rs((c['balance'] as num?)?.toDouble() ?? 0)}',
                    ),
                    onTap: () => setState(() {
                      widget.nameCtrl.text = c['name'] as String? ?? '';
                      widget.phoneCtrl.text = c['phone'] as String? ?? '';
                    }),
                  ),
                ),
              ),
        const SizedBox(height: 8),
        TextField(
          controller: widget.phoneCtrl,
          keyboardType: TextInputType.phone,
          decoration: Ui.dec('Customer phone (03xx…)'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Load — Buy Load + end-of-day Sell Load + summary
// ---------------------------------------------------------------------------

class LoadPage extends StatefulWidget {
  const LoadPage({super.key, this.store});

  /// Explicit store — Home shortcuts push this page above the shell's
  /// StoreScope, so the store must travel with the page. Null falls back
  /// to the nearest scope (or the last installed store).
  final ShopStore? store;

  @override
  State<LoadPage> createState() => _LoadPageState();
}

class _LoadPageState extends State<LoadPage> {
  String _buyCompany = 'Zong';
  final _invested = TextEditingController();
  final _worth = TextEditingController();
  // Phase 4.1 — Sell Load takes TWO inputs only: Load Sold + Commission.
  String _sellCompany = 'Zong';
  final _sold = TextEditingController();
  final _commission = TextEditingController();
  String? _buyError;
  String? _sellError;
  // Phase 4.1 — date filter for the End-of-Day Summary + Load history.
  DateTime _date = Ui.nowPk();

  @override
  void dispose() {
    _invested.dispose();
    _worth.dispose();
    _sold.dispose();
    _commission.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final dateKey = Ui.dateKeyOf(_date);
    final summary = store.loadDaySummary(dateKey);
    final invested = double.tryParse(_invested.text) ?? 0;
    final worth = double.tryParse(_worth.text) ?? 0;
    final preview = invested > 0
        ? buyLoadMath(invested: invested, worth: worth)
        : null;
    // Phase 4.1 — live Sell Load preview from the real current balance.
    final sold = double.tryParse(_sold.text) ?? 0;
    final commission = double.tryParse(_commission.text) ?? 0;
    final sellMath = sellLoadSimpleMath(
      sold: sold,
      commission: commission,
      loadBalance: store.loadBalance(_sellCompany),
    );
    final sellHint = (sold > 0 || commission > 0)
        ? validateSellLoadSimple(sold: sold, commission: commission)
        : null;
    final history = store.rowsOn('loadTxns', dateKey).reversed.toList();
    return ListenableBuilder(
      listenable: store,
      builder: (_, _) => Scaffold(
        appBar: AppBar(title: const Text('Load')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DateFilterBar(
              dateKey: dateKey,
              onPick: (d) => setState(() => _date = d),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Load balance',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    ...kLoadCompanies.map(
                      (c) => Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [Text(c), Text(rs(store.loadBalance(c)))],
                      ),
                    ),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Total load',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          rs(store.loadTotal()),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    Text(
                      'Cash in shop: ${rs(store.cashBalance)}',
                      style: const TextStyle(color: ShopTheme.muted),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Buy Load',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _buyCompany,
              decoration: Ui.dec('Company'),
              items: [
                for (final c in kLoadCompanies)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _buyCompany = v ?? 'Zong'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _invested,
                    keyboardType: TextInputType.number,
                    decoration: Ui.dec('Invested (Rs)'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _worth,
                    keyboardType: TextInputType.number,
                    decoration: Ui.dec('Worth received (Rs)'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Ui.amountChips(_invested, onPick: () => setState(() {})),
            if (preview != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Bonus: ${rs(preview.bonus)} · Rate: '
                  '${preview.ratePer1000.toStringAsFixed(0)} per Rs 1,000',
                  style: const TextStyle(color: ShopTheme.green),
                ),
              ),
            if (_buyError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _buyError!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () async {
                setState(() => _buyError = null);
                try {
                  final bonus = await store.buyLoad(
                    company: _buyCompany,
                    invested: invested,
                    worth: worth,
                  );
                  if (!mounted) return;
                  Ui.snack(
                    context,
                    'Load bought — $_buyCompany +${rs(worth)} '
                    '(bonus ${rs(bonus)}). Cash −${rs(invested)}.',
                  );
                  setState(() {
                    _invested.clear();
                    _worth.clear();
                  });
                } catch (e) {
                  setState(() => _buyError = '$e');
                }
              },
              child: const Text('Buy Load'),
            ),
            const Divider(height: 32),
            const Text(
              'Sell Load — end of day, ONE entry',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const Text(
              'Enter 2 numbers only. Load drops by Sold minus Commission.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _sellCompany,
              decoration: Ui.dec('Company sold (deducted from)'),
              items: [
                for (final c in kLoadCompanies)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _sellCompany = v ?? 'Zong'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sold,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('Load Sold Today (Rs)'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Ui.amountChips(_sold, onPick: () => setState(() {})),
            const SizedBox(height: 8),
            TextField(
              controller: _commission,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('Commission Earned (Rs)'),
              onChanged: (_) => setState(() {}),
            ),
            if (sold > 0 || commission > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Deducted = Sold − Commission = ${rs(sellMath.deducted)} · '
                  '$_sellCompany load ${rs(store.loadBalance(_sellCompany))} '
                  '− ${rs(sellMath.deducted)} = ${rs(sellMath.remainingLoad)} left · '
                  'Cash +${rs(sold)} · Profit +${rs(commission)}',
                  style: const TextStyle(color: ShopTheme.green),
                ),
              ),
            if (sellHint != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  sellHint,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            if (_sellError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _sellError!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () async {
                final err = await store.sellLoadSimple(
                  company: _sellCompany,
                  sold: sold,
                  commission: commission,
                );
                if (!mounted) return;
                if (err != null) {
                  setState(() => _sellError = err);
                  return;
                }
                setState(() {
                  _sellError = null;
                  _sold.clear();
                  _commission.clear();
                });
                Ui.snack(
                  context,
                  'End-of-day load sale saved — Deducted '
                  '${rs(sellMath.deducted)}, Cash +${rs(sold)}, '
                  'Profit +${rs(commission)}.',
                );
              },
              child: const Text('Save end-of-day Load sale'),
            ),
            const Divider(height: 32),
            Text(
              'End-of-day Load Summary — ${Ui.displayDate(dateKey)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            ...[
              ('Purchased (invested)', summary['purchased'] ?? 0),
              ('Worth received', summary['worthReceived'] ?? 0),
              ('Bonus', summary['bonus'] ?? 0),
              ('Given', summary['given'] ?? 0),
              ('Deducted', summary['deducted'] ?? 0),
              ('Remaining load', summary['remaining'] ?? 0),
              ('Commission', summary['commission'] ?? 0),
              ('Cash collected', summary['cashCollected'] ?? 0),
            ].map(
              (e) => Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(e.$1), Text(rs(e.$2))],
              ),
            ),
            const Divider(height: 32),
            const Text(
              'Load history',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            if (history.isEmpty)
              Ui.empty('No load records on this date')
            else
              ...history
                  .take(20)
                  .map(
                    (t) => ListTile(
                      leading: Icon(
                        t['kind'] == 'buy'
                            ? Icons.add_circle
                            : Icons.remove_circle,
                        color: t['kind'] == 'buy'
                            ? ShopTheme.green
                            : ShopTheme.orange,
                      ),
                      title: Text(
                        '${t['kind'] == 'buy' ? 'Buy' : 'Sell'} — ${t['company'] ?? ''}',
                      ),
                      subtitle: Text('${t['date'] ?? ''}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            rs(
                              ((t['kind'] == 'buy' ? t['worth'] : t['given'])
                                          as num?)
                                      ?.toDouble() ??
                                  0,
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
                              'loadTxns',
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
// Online Accounts — Send / Withdraw / Deposit, only the linked account moves
// ---------------------------------------------------------------------------

class OnlineAccountsPage extends StatefulWidget {
  const OnlineAccountsPage({super.key, this.store});

  /// Explicit store — Home shortcuts push this page above the shell's
  /// StoreScope, so the store must travel with the page. Null falls back
  /// to the nearest scope (or the last installed store).
  final ShopStore? store;

  @override
  State<OnlineAccountsPage> createState() => _OnlineAccountsPageState();
}

class _OnlineAccountsPageState extends State<OnlineAccountsPage> {
  String _account = 'Easypaisa';
  String _kind = 'send';
  final _amount = TextEditingController();
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  String? _error;
  String? _result;

  @override
  void dispose() {
    _amount.dispose();
    _customer.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final accounts = store.col('onlineAccounts');
    // ONE fee store (fix 4): the rates come from etRates — the same
    // pair the invoice lines and Quick Sale read.
    final sendRate = store.etRateFor('send');
    final withdrawRate = store.etRateFor('withdraw');
    final amount = double.tryParse(_amount.text) ?? 0;
    final fee = _kind == 'deposit'
        ? 0.0
        : onlineFeeFor(amount, _kind == 'withdraw' ? withdrawRate : sendRate);
    final effects = onlineTxnEffects(kind: _kind, amount: amount, fee: fee);
    return StoreScope(
      store: store,
      child: ListenableBuilder(
        listenable: store,
        builder: (_, _) => Scaffold(
          appBar: AppBar(title: const Text('Online Accounts')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Balances',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      ...accounts.map(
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
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total online',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            rs(store.onlineTotal()),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Send / Withdraw / Deposit',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _account,
                decoration: Ui.dec('Linked account (only this one moves)'),
                items: [
                  for (final a in accounts)
                    DropdownMenuItem(
                      value: a['name'] as String,
                      child: Text(
                        '${a['name']} — ${rs((a['balance'] as num?)?.toDouble() ?? 0)}',
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _account = v ?? 'Easypaisa'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _kind,
                decoration: Ui.dec('Type'),
                items: const [
                  DropdownMenuItem(value: 'send', child: Text('Send')),
                  DropdownMenuItem(value: 'withdraw', child: Text('Withdraw')),
                  DropdownMenuItem(
                    value: 'deposit',
                    child: Text('Deposit / Cash In'),
                  ),
                ],
                onChanged: (v) => setState(() => _kind = v ?? 'send'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: Ui.dec('Amount (Rs)'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Ui.amountChips(_amount, onPick: () => setState(() {})),
              if (amount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _kind == 'send'
                        ? 'Fee ${rs(fee)} (Rs $sendRate / 1,000) · '
                              '$_account ${rs(effects.accountDelta)} · '
                              'Cash ${rs(effects.cashDelta)} · Profit ${rs(fee)}'
                        : _kind == 'withdraw'
                        ? 'Fee ${rs(fee)} (Rs $withdrawRate / 1,000) · '
                              '$_account ${rs(effects.accountDelta)} · '
                              'Cash ${rs(effects.cashDelta)} · Profit ${rs(fee)}'
                        : '$_account +${rs(amount)} · Cash −${rs(amount)} · No fee',
                    style: const TextStyle(color: ShopTheme.muted),
                  ),
                ),
              const SizedBox(height: 8),
              LinkCustomerField(nameCtrl: _customer, phoneCtrl: _phone),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              if (_result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _result!,
                    style: const TextStyle(color: ShopTheme.green),
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () async {
                  setState(() {
                    _error = null;
                    _result = null;
                  });
                  try {
                    final charged = await store.recordOnlineTxn(
                      account: _account,
                      kind: _kind,
                      amount: amount,
                      customer: _customer.text.trim(),
                      phone: _phone.text.trim(),
                    );
                    if (!mounted) return;
                    setState(() {
                      _result = _kind == 'deposit'
                          ? 'Deposited ${rs(amount)} into $_account.'
                          : 'Saved — fee ${rs(charged)}. Only $_account moved.';
                      _amount.clear();
                    });
                  } catch (e) {
                    setState(() => _error = '$e');
                  }
                },
                child: const Text('Save transaction'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final name = await Ui.textPrompt(
                    context,
                    title: 'Add online account',
                    label: 'Account name (e.g. Meezan Bank)',
                  );
                  if (name == null || name.isEmpty) return;
                  await store.addOnlineAccount(name);
                  if (mounted) setState(() => _account = name);
                },
                icon: const Icon(Icons.add),
                label: const Text('Add another account'),
              ),
              const Divider(height: 32),
              const Text(
                'History',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              ...store
                  .col('etxns')
                  .reversed
                  .take(30)
                  .map(
                    (t) => ListTile(
                      leading: const Icon(Icons.account_balance),
                      title: Text('${t['provider'] ?? ''} ${t['type'] ?? ''}'),
                      subtitle: Text(
                        '${t['customer'] ?? ''} · ${t['date'] ?? ''}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(rs((t['amount'] as num?)?.toDouble() ?? 0)),
                              Text(
                                'Fee ${rs((t['commission'] as num?)?.toDouble() ?? 0)}',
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
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New Sale → Invoice (mixed lines, one invoice)
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// New Sale → Invoice (mixed lines, one invoice) + Quick Sale
// ---------------------------------------------------------------------------

/// Print-service group headings, in v16 order: Photo, Colour, B&W.
/// (The store's printGroupOf returns exactly these labels, or ''.)
const _printGroupOrder = ['Photo', 'Colour', 'B&W'];

String _printGroupLabel(String group) => switch (group) {
  'Photo' => 'Photo',
  'Colour' => 'Colour',
  'B&W' => 'Black & White',
  _ => group,
};

class InvoicePage extends StatefulWidget {
  const InvoicePage({super.key, this.store, this.startWithPrint = false});

  /// Explicit store — Home shortcuts / Sell / Invoices push this page
  /// above the shell's StoreScope, so the store must travel with the
  /// page. Null falls back to the nearest scope (or the last installed
  /// store).
  final ShopStore? store;

  /// Open with the Print line picker already showing (from the
  /// Printing history "+ New Print Sale" button).
  final bool startWithPrint;

  @override
  State<InvoicePage> createState() => _InvoicePageState();
}

class _InvoicePageState extends State<InvoicePage> {
  final List<InvoiceLine> _lines = [];
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _paid = TextEditingController();
  String _pocket = 'Cash';
  double _discount = 0;
  // Invoice preview format: 'classic' | 'minimal' | 'professional' |
  // 'text' | 'thermal' — same five as the web v16b invoice (Classic,
  // Minimal, Professional, Text, Thermal). Professional is the full
  // designed invoice and the default, matching the web's default tab.
  String _format = 'professional';
  // "Save this customer permanently" — ticked by default; untick for a
  // one-time walk-in whose details should NOT be kept. Unticked, the
  // invoice is saved as Walk-in (no name/phone stored anywhere).
  bool _saveCustomer = true;
  String? _error;
  // Fix 6 — double-save guard: one key per form save, regenerated
  // after each successful save, so a double-tap on Save / Save+Print /
  // WhatsApp posts the invoice once; _saving disables the buttons
  // while the save is in flight.
  bool _saving = false;
  String _saveKey = ShopStore.newId('save');

  ShopStore get store => widget.store ?? _store(context);

  double get _linesTotal => _lines.fold(0.0, (a, l) => a + l.total);
  double get _total => (_linesTotal - _discount).clamp(0, double.infinity);
  double get _paidNow => double.tryParse(_paid.text) ?? 0;
  double get _due => (_total - _paidNow).clamp(0, double.infinity);

  /// Lines actually saved: the form lines plus a negative 'Discount'
  /// product line when a discount is set (no stock, no order — it only
  /// lowers the invoice total and the sale amounts, like a discount
  /// row on a paper bill).
  List<InvoiceLine> get _effectiveLines => [
    ..._lines,
    if (_discount > 0)
      InvoiceLine(kind: 'product', name: 'Discount', price: -_discount),
  ];

  @override
  void initState() {
    super.initState();
    if (widget.startWithPrint) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _addPrintingLine());
    }
  }

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _address.dispose();
    _paid.dispose();
    super.dispose();
  }

  Future<void> _addStockLine() async {
    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Pick product (or scan)'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, {'__scan__': true}),
            child: const Text('Scan QR / barcode'),
          ),
          for (final p in store.col('stock').take(20))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text(
                '${p['name']} — ${rs((p['sell'] as num?)?.toDouble() ?? 0)} '
                '(Qty ${(p['qty'] as num?) ?? 0})',
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    if (picked['__scan__'] == true) {
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ScanPage(
            onCode: (code) {
              final match = store
                  .col('stock')
                  .where(
                    (p) =>
                        (p['code'] as String?)?.toUpperCase() ==
                            code.toUpperCase() ||
                        (p['imei'] as String?) == code,
                  );
              if (match.isNotEmpty) {
                final p = match.first;
                setState(() {
                  _lines.add(
                    InvoiceLine(
                      kind: 'product',
                      name: p['name'] as String? ?? '',
                      price: (p['sell'] as num?)?.toDouble() ?? 0,
                      productId: p['id'] as String?,
                    ),
                  );
                });
              } else {
                Ui.snack(context, 'No product found for code $code');
              }
            },
          ),
        ),
      );
      return;
    }
    final qty = await Ui.moneyPrompt(
      context,
      title: 'Quantity — ${picked['name']}',
      initial: 1,
    );
    if (qty == null) return;
    setState(() {
      _lines.add(
        InvoiceLine(
          kind: 'product',
          name: picked['name'] as String? ?? '',
          price: (picked['sell'] as num?)?.toDouble() ?? 0,
          qty: qty.toInt(),
          productId: picked['id'] as String?,
        ),
      );
    });
  }

  /// Print line: pick ONLY a Printing-category service, grouped under
  /// Photo / Colour / Black & White. The price auto-fills READ-ONLY
  /// from the Services List rate — Total = price × qty, flat, no
  /// tiered rates anywhere. Single/Duplex is recorded only (same rate).
  Future<void> _addPrintingLine() async {
    final services = store.printingServices();
    if (services.isEmpty) {
      Ui.snack(
        context,
        'No printing services yet — add them in Services List first.',
      );
      return;
    }
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Printing — pick a service'),
        children: [
          for (final group in _printGroupOrder) ...[
            if (services.any(
              (s) => store.printGroupOf(s['name'] as String? ?? '') == group,
            ))
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                child: Text(
                  _printGroupLabel(group),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            for (final s in services.where(
              (s) => store.printGroupOf(s['name'] as String? ?? '') == group,
            ))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, s['name'] as String),
                child: Text(
                  '${s['name']} — ${rs(store.printRateForService(s['name'] as String? ?? ''))} / page',
                ),
              ),
          ],
          // Services whose group is none of the three (should not
          // happen) still show, under no heading, rather than vanishing.
          for (final s in services.where(
            (s) => !_printGroupOrder.contains(
              store.printGroupOf(s['name'] as String? ?? ''),
            ),
          ))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s['name'] as String),
              child: Text(
                '${s['name']} — ${rs(store.printRateForService(s['name'] as String? ?? ''))} / page',
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final result = await showDialog<({int qty, String duplex})>(
      context: context,
      builder: (ctx) => _PrintLineDialog(
        serviceName: picked,
        rate: store.printRateForService(picked),
      ),
    );
    if (result == null) return;
    setState(() {
      _lines.add(
        InvoiceLine(
          kind: 'printing',
          name: '$picked — ${result.duplex}',
          price: store.printRateForService(picked),
          qty: result.qty,
        ),
      );
    });
  }

  Future<void> _addServiceLine() async {
    final svc = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Add service'),
        children: [
          for (final s in store.nonPrintingServices())
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Text(
                '${s['name']} — ${rs((s['price'] as num?)?.toDouble() ?? 0)}',
              ),
            ),
        ],
      ),
    );
    if (svc == null) return;
    final price = await Ui.moneyPrompt(
      context,
      title: 'Price — ${svc['name']}',
      initial: (svc['price'] as num?)?.toDouble() ?? 0,
    );
    if (price == null) return;
    setState(() {
      _lines.add(
        InvoiceLine(
          kind: 'service',
          name: svc['name'] as String? ?? '',
          price: price,
        ),
      );
    });
  }

  /// Custom line (web v16b part 4): free-text Item Name + editable Price
  /// + editable Qty, Total = Price × Qty. It saves on the invoice, into
  /// Sales (type 'custom', ledger group 'sales') and into the money
  /// ledger — but it creates NO permanent service and never touches
  /// stock. Changing the line later changes only this invoice.
  Future<void> _addCustomLine() async {
    final name = await Ui.textPrompt(
      context,
      title: 'Custom line — item name',
      label: 'e.g. Urgent file work',
    );
    if (name == null || name.isEmpty) return;
    if (!mounted) return;
    final price = await Ui.moneyPrompt(
      context,
      title: 'Price — $name',
      initial: 0,
    );
    if (price == null) return;
    if (!mounted) return;
    final qty = await Ui.moneyPrompt(
      context,
      title: 'Quantity — $name',
      initial: 1,
    );
    if (qty == null) return;
    setState(() {
      _lines.add(
        InvoiceLine(
          kind: 'custom',
          name: name,
          price: price,
          qty: qty.toInt().clamp(1, 100000),
        ),
      );
    });
  }

  /// Saved-customers picker: every permanent customer with name +
  /// phone + Balance Due + last payment. Tap to fill Name / Phone /
  /// Address / last payment method.
  Future<void> _pickSavedCustomer() async {
    final customers = store.col('customers');
    if (customers.isEmpty) {
      Ui.snack(context, 'No saved customers yet.');
      return;
    }
    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Saved customers'),
        children: [
          for (final c in customers)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, c),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c['name'] as String? ?? '',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${c['phone'] as String? ?? ''} · Due '
                    '${rs((c['balance'] as num?)?.toDouble() ?? 0)}'
                    '${(c['lastPayment'] as String?)?.isNotEmpty == true ? ' · Last pay: ${c['lastPayment']}' : ''}',
                    style: const TextStyle(color: ShopTheme.muted),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    setState(() {
      _customer.text = picked['name'] as String? ?? '';
      _phone.text = picked['phone'] as String? ?? '';
      _address.text = picked['address'] as String? ?? '';
      final lastPay = picked['lastPayment'] as String? ?? '';
      if (kInvoicePockets.contains(lastPay)) _pocket = lastPay;
    });
  }

  String _invoiceText(String number) {
    final buf = StringBuffer()
      ..writeln('Afzal E Services — Invoice $number')
      ..writeln(
        // v16.1d: Text invoice date + current PKT time.
        'Date: ${Ui.todayKey()} · ${Ui.pkTimeStr()} · Customer: ${_customer.text.trim().isEmpty ? 'Walk-in' : _customer.text.trim()}',
      )
      ..writeln('--------------------------------');
    for (final l in _effectiveLines) {
      buf.writeln('${l.name} × ${l.qty} — ${rs(l.total)}');
    }
    buf
      ..writeln('--------------------------------')
      ..writeln('Total: ${rs(_total)}')
      ..writeln('Paid: ${rs(_paidNow)}')
      ..writeln('Balance Due: ${rs(_due)}')
      ..writeln(
        'Afzal E Services, Near NADRA, Garhi Kapoora, Mardan — 03161185662',
      );
    return buf.toString();
  }

  /// Thermal receipt text (web v16b 'Thermal' format): 24 characters
  /// wide, plain monospace — the same receipt shown in the Thermal
  /// preview, saved as Thermal PDF, and sent to a thermal printer.
  String _thermalText(String number) {
    const w = 24;
    final shopName = 'Afzal E Services';
    final cust = _customer.text.trim().isEmpty
        ? 'Walk-in'
        : _customer.text.trim();
    final phone = _phone.text.trim();
    final lines = <String>[
      shopName,
      '=' * w,
      'Near NADRA, Garhi Kapoora,',
      'Mardan',
      '03161185662',
      // v16.1d: thermal receipt date + current PKT time (22 chars).
      '${Ui.todayKey()} ${Ui.pkTimeStr()}',
      '=' * w,
      'Inv: $number',
      'Pay: $_pocket',
      '-' * w,
      'Customer: ${cust.length > 14 ? cust.substring(0, 14) : cust}',
      if (phone.isNotEmpty)
        'Phone: ${phone.length > w - 7 ? phone.substring(0, w - 7) : phone}',
      '-' * w,
      for (final l in _effectiveLines)
        '${l.name.length > w - 2 ? l.name.substring(0, w - 2) : l.name}\n'
            ' ${l.qty}x ${rs(l.price)}=${rs(l.total)}',
      '-' * w,
      if (_discount > 0) 'Sub: ${rs(_linesTotal)}\nDisc:-${rs(_discount)}',
      'TOTAL: ${rs(_total)}',
      if (_due > 0) 'Rem:  ${rs(_due)}',
      '=' * w,
      _due <= 0 && _total > 0 ? '✓ PAID' : '✗ UNPAID',
      '=' * w,
      'Thank you!',
      '03161185662',
      '=' * w,
    ];
    return lines.join('\n');
  }

  /// Thermal PDF: the same 24-char receipt as a narrow (80mm) PDF,
  /// saved/shared via the system share sheet.
  Future<Uint8List> _thermalPdfBytes(String number) async {
    final doc = pw.Document();
    final receiptLines = _thermalText(number).split('\n');
    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          80 * PdfPageFormat.mm,
          297 * PdfPageFormat.mm,
        ),
        margin: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        build: (pw.Context ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final line in receiptLines)
              pw.Text(
                line,
                style: pw.TextStyle(
                  font: pw.Font.courier(),
                  fontSize: 10,
                  fontWeight: line.startsWith('=') || line.startsWith('TOTAL')
                      ? pw.FontWeight.bold
                      : pw.FontWeight.normal,
                ),
              ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  Future<void> _shareThermalPdf() async {
    final number = store.nextInvoiceNumberForToday();
    final bytes = await _thermalPdfBytes(number);
    await Printing.sharePdf(bytes: bytes, filename: 'thermal-$number.pdf');
  }

  /// Thermal Print: sends the receipt to a paired Bluetooth thermal
  /// printer. No Bluetooth printer plugin is wired into this build, so
  /// there is never a paired printer to send to — the dialog says so
  /// plainly and offers Thermal PDF instead (the working path).
  Future<void> _thermalPrint() async {
    final goPdf = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Thermal Print'),
        content: const Text(
          'No thermal printer paired — use Thermal PDF instead.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Thermal PDF'),
          ),
        ],
      ),
    );
    if (goPdf == true) await _shareThermalPdf();
  }

  Future<void> _save({bool andPrint = false, bool whatsapp = false}) async {
    if (_saving) return;
    _saving = true;
    setState(() => _error = null);
    if (_lines.isEmpty) {
      setState(() {
        _error = 'Add at least one line first.';
        _saving = false;
      });
      return;
    }
    if (_paidNow > _total + 0.01) {
      setState(() {
        _error =
            'Paid now (${rs(_paidNow)}) is more than the total '
            '(${rs(_total)}).';
        _saving = false;
      });
      return;
    }
    try {
      // Unticked "Save this customer permanently": the invoice is a
      // Walk-in — no name or phone is stored anywhere.
      final keepCustomer = _saveCustomer;
      // The store posts paid money into the picked online pocket's
      // ledger; make sure that pocket has an account row, or it would
      // not count in the Online total ('Bank' has no seeded row).
      if (_pocket != 'Cash' && _pocket != 'Udhar') {
        await store.addOnlineAccount(_pocket);
      }
      final number = await store.createInvoice(
        lines: _effectiveLines,
        paidNow: _paidNow,
        pocket: _pocket,
        customer: keepCustomer ? _customer.text.trim() : '',
        phone: keepCustomer ? _phone.text.trim() : '',
        address: keepCustomer ? _address.text.trim() : '',
        idempotencyKey: _saveKey,
      );
      if (!mounted) return;
      final customer = keepCustomer ? _customer.text.trim() : '';
      final phone = keepCustomer ? _phone.text.trim() : '';
      final paid = _due <= 0;
      final savedTotal = _total;
      final savedDue = _due;
      final text = _invoiceText(number);
      setState(() {
        _lines.clear();
        _paid.clear();
        _discount = 0;
        // Fresh key for the next invoice — this one's key is spent.
        _saveKey = ShopStore.newId('save');
      });
      Ui.snack(
        context,
        paid
            ? 'Invoice $number saved — Paid.'
            : 'Invoice $number saved — balance due ${rs(savedDue)} (Khata).',
      );
      if (andPrint) {
        await SharePlus.instance.share(ShareParams(text: text));
      }
      if (whatsapp) {
        if (phone.isNotEmpty) {
          final uri = Uri.parse(waLink(phone, text));
          if (await canLaunchUrl(uri)) {
            await launchUrl(uri);
          }
        } else {
          await SharePlus.instance.share(ShareParams(text: text));
        }
      }
      if (paid && customer.isNotEmpty) {
        await showThankYou(
          context,
          store,
          orderId: number,
          customerName: customer,
          orderNo: number,
          total: savedTotal,
          phone: phone,
        );
      }
    } on StateError catch (e) {
      // e.g. not enough balance in the picked online pocket — the
      // store saved nothing; show its exact message.
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Live invoice preview — FIRST on the phone, above the form.
  /// Five formats, same as web v16b: Classic, Minimal, Professional,
  /// Text, Thermal. The picker switches the preview live; Thermal adds
  /// Thermal Print / Thermal PDF buttons.
  Widget _previewCard() {
    final number = store.nextInvoiceNumberForToday();
    final cust = _customer.text.trim().isEmpty
        ? 'Walk-in'
        : _customer.text.trim();
    final phone = _phone.text.trim();
    final address = _address.text.trim();
    final paid = _due <= 0 && _total > 0;
    final stamp = paid ? '✓ PAID' : '✗ UNPAID';
    final stampColor = paid ? ShopTheme.green : Colors.red;

    Widget lineRows({bool numbered = false, bool showUnit = false}) {
      if (_lines.isEmpty) {
        return const Text(
          'No lines yet — add stock, printing or a service below.',
          style: TextStyle(color: ShopTheme.muted),
        );
      }
      return Column(
        children: [
          for (var i = 0; i < _lines.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      numbered
                          ? '${i + 1}. ${_lines[i].name}'
                          : '${_lines[i].name} × ${_lines[i].qty}',
                    ),
                  ),
                  if (showUnit)
                    Text(
                      '${rs(_lines[i].price)} × ${_lines[i].qty}   ',
                      style: const TextStyle(color: ShopTheme.muted),
                    ),
                  Text(
                    rs(_lines[i].total),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    Widget totalsBox({bool grand = false}) => Column(
      children: [
        if (_discount > 0)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Discount'),
              Text(
                '− ${rs(_discount)}',
                style: const TextStyle(color: Colors.red),
              ),
            ],
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'TOTAL',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: grand ? 16 : 14,
              ),
            ),
            Text(
              rs(_total),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: grand ? 16 : 14,
              ),
            ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [const Text('Paid now'), Text(rs(_paidNow))],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Balance Due'),
            Text(
              rs(_due),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: _due > 0 ? ShopTheme.orange : ShopTheme.green,
              ),
            ),
          ],
        ),
      ],
    );

    Widget classicBody() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: ShopTheme.navy,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                'Afzal E Services',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              Text(
                'Near NADRA, Garhi Kapoora, Mardan — 03161185662',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(cust, style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(number, style: const TextStyle(color: ShopTheme.muted)),
          ],
        ),
        Text(Ui.todayKey(), style: const TextStyle(color: ShopTheme.muted)),
        const Divider(),
        lineRows(),
        const Divider(),
        totalsBox(),
      ],
    );

    Widget minimalBody() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Afzal E Services',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            Text(number, style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        Text(
          'Near NADRA, Garhi Kapoora, Mardan · 03161185662',
          style: const TextStyle(color: ShopTheme.muted, fontSize: 11),
        ),
        Text(Ui.todayKey(), style: const TextStyle(color: ShopTheme.muted)),
        const SizedBox(height: 8),
        Text('Billed to: $cust'),
        if (phone.isNotEmpty)
          Text(phone, style: const TextStyle(color: ShopTheme.muted)),
        const Divider(),
        lineRows(),
        const Divider(),
        totalsBox(),
      ],
    );

    Widget professionalBody() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ShopTheme.navy,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Afzal E Services',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              const Text(
                '📍 Near NADRA, Garhi Kapoora, Mardan',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
              const Text(
                '📞 03161185662  |  WhatsApp: 03161185662',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Invoice $number',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Chip(
                    label: Text(
                      stamp,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                    backgroundColor: stampColor,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'BILL TO',
                    style: TextStyle(
                      color: ShopTheme.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    cust,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (phone.isNotEmpty) Text(phone),
                  if (address.isNotEmpty) Text(address),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Text(
                  'DATE & PAYMENT',
                  style: TextStyle(
                    color: ShopTheme.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  _pocket,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                // v16.1d: receipt date + current PKT time.
                Text('${Ui.todayKey()} · ${Ui.pkTimeStr()}'),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: ShopTheme.navy.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Row(
            children: [
              Expanded(
                child: Text(
                  '#  Description',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
              SizedBox(
                width: 76,
                child: Text(
                  'Unit Price',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
              SizedBox(
                width: 30,
                child: Text(
                  'Qty',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
              SizedBox(
                width: 70,
                child: Text(
                  'Amount',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        lineRows(numbered: true, showUnit: true),
        const Divider(),
        totalsBox(grand: true),
        const SizedBox(height: 10),
        const Text(
          'Thank you for choosing Afzal E Services! 🙏',
          style: TextStyle(color: ShopTheme.muted, fontSize: 12),
        ),
      ],
    );

    Widget textBody() => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(6),
      ),
      child: SelectableText(
        _invoiceText(number),
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      ),
    );

    Widget thermalBody() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(6),
          ),
          child: SelectableText(
            _thermalText(number),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _thermalPrint,
                icon: const Icon(Icons.print, size: 18),
                label: const Text('Thermal Print'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _shareThermalPdf,
                icon: const Icon(Icons.picture_as_pdf, size: 18),
                label: const Text('Thermal PDF'),
              ),
            ),
          ],
        ),
      ],
    );

    return Card(
      color: ShopTheme.navy.withValues(alpha: .05),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Invoice preview',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                DropdownButton<String>(
                  value: _format,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'classic', child: Text('Classic')),
                    DropdownMenuItem(value: 'minimal', child: Text('Minimal')),
                    DropdownMenuItem(
                      value: 'professional',
                      child: Text('Professional'),
                    ),
                    DropdownMenuItem(value: 'text', child: Text('Text')),
                    DropdownMenuItem(value: 'thermal', child: Text('Thermal')),
                  ],
                  onChanged: (v) =>
                      setState(() => _format = v ?? 'professional'),
                ),
              ],
            ),
            Text(
              'Next invoice: $number',
              style: const TextStyle(color: ShopTheme.muted),
            ),
            const SizedBox(height: 8),
            switch (_format) {
              'classic' => classicBody(),
              'minimal' => minimalBody(),
              'text' => textBody(),
              'thermal' => thermalBody(),
              _ => professionalBody(),
            },
          ],
        ),
      ),
    );
  }

  Widget _invoiceTab() => Column(
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _previewCard(),
            const SizedBox(height: 8),
            const Text(
              'Walk-in or link a customer',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _pickSavedCustomer,
                icon: const Icon(Icons.people, size: 18),
                label: const Text('Saved customers'),
              ),
            ),
            const SizedBox(height: 8),
            LinkCustomerField(nameCtrl: _customer, phoneCtrl: _phone),
            const SizedBox(height: 8),
            TextField(
              controller: _address,
              decoration: Ui.dec('Customer address (optional)'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Save this customer permanently'),
              subtitle: const Text(
                'Untick for a one-time walk-in — the invoice is saved '
                'as Walk-in and nothing is kept.',
              ),
              value: _saveCustomer,
              onChanged: (v) => setState(() => _saveCustomer = v ?? true),
            ),
            const Divider(height: 32),
            const Text(
              'Lines — stock, printing and service in ONE invoice',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () =>
                      pushStorePage(context, store, LoadPage(store: store)),
                  icon: const Icon(Icons.phone_android, size: 18),
                  label: const Text('📱 Load'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () =>
                      pushStorePage(context, store, OnlinePage(store: store)),
                  icon: const Icon(Icons.account_balance, size: 18),
                  label: const Text('💸 Online'),
                ),
              ],
            ),
            const Text(
              'Load and Online are recorded on their own pages.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('+ Product'),
                  onPressed: _addStockLine,
                ),
                ActionChip(
                  label: const Text('+ Print'),
                  onPressed: _addPrintingLine,
                ),
                ActionChip(
                  label: const Text('+ Service'),
                  onPressed: _addServiceLine,
                ),
                ActionChip(
                  label: const Text('+ Custom'),
                  onPressed: _addCustomLine,
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Line prices are per-invoice only — changing one never '
              'changes the Services List or Stock price.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            if (_lines.isEmpty)
              Ui.empty('No lines yet — add stock, printing or a service.')
            else
              // Per-line editable price + qty (tap either to change it):
              // changing a line's price changes ONLY this invoice, never
              // the Services List or Stock price (the line is replaced
              // with a new InvoiceLine carrying the edited price/qty).
              ..._lines.asMap().entries.map((e) {
                final line = e.value;
                Future<void> editPrice() async {
                  final p = await Ui.moneyPrompt(
                    context,
                    title: 'Price — ${line.name}',
                    initial: line.price,
                  );
                  if (p == null || p == line.price) return;
                  setState(() {
                    _lines[e.key] = InvoiceLine(
                      kind: line.kind,
                      name: line.name,
                      price: p,
                      qty: line.qty,
                      productId: line.productId,
                      provider: line.provider,
                      txnAmount: line.txnAmount,
                    );
                  });
                }

                Future<void> editQty() async {
                  final q = await Ui.moneyPrompt(
                    context,
                    title: 'Quantity — ${line.name}',
                    initial: line.qty.toDouble(),
                  );
                  if (q == null || q < 1 || q.toInt() == line.qty) return;
                  setState(() {
                    _lines[e.key] = InvoiceLine(
                      kind: line.kind,
                      name: line.name,
                      price: line.price,
                      qty: q.toInt(),
                      productId: line.productId,
                      provider: line.provider,
                      txnAmount: line.txnAmount,
                    );
                  });
                }

                return ListTile(
                  title: Text(line.name),
                  subtitle: Text(line.kind),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: editPrice,
                        child: Text(rs(line.price)),
                      ),
                      TextButton(
                        onPressed: editQty,
                        child: Text('× ${line.qty}'),
                      ),
                      Text(
                        rs(line.total),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => setState(() => _lines.removeAt(e.key)),
                      ),
                    ],
                  ),
                );
              }),
            const Divider(),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _pocket,
              decoration: Ui.dec('Payment method'),
              items: [
                for (final p in kInvoicePockets)
                  DropdownMenuItem(value: p, child: Text(p)),
              ],
              onChanged: (v) => setState(() => _pocket = v ?? 'Cash'),
            ),
            // The picked pocket's live balance, right under the picker.
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _pocket == 'Cash'
                    ? 'Cash in shop: ${rs(store.cashBalance)}'
                    : _pocket == 'Udhar'
                    ? 'Udhar — no pocket moves; Balance Due goes up.'
                    : '$_pocket balance: ${rs(store.onlineBalance(_pocket))}',
                style: const TextStyle(color: ShopTheme.muted, fontSize: 12),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _paid,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: Ui.dec(
                'Paid now (Rs)',
                hint: _pocket == 'Udhar'
                    ? 'Udhar — leave 0'
                    : 'Amount paid now',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: Ui.dec('Discount Rs'),
              onChanged: (v) =>
                  setState(() => _discount = double.tryParse(v) ?? 0),
            ),
          ],
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          border: Border(top: BorderSide(color: Colors.grey.shade300)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Total'),
                Text(
                  rs(_total),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Balance Due (Total − Paid)'),
                Text(
                  rs(_due),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: _due > 0 ? ShopTheme.orange : ShopTheme.green,
                  ),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _saving ? null : () => _save(),
                    icon: const Icon(Icons.receipt_long),
                    label: const Text('Save Invoice'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : () => _save(andPrint: true),
                    icon: const Icon(Icons.print, size: 18),
                    label: const Text('Save + Print'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : () => _save(whatsapp: true),
                    icon: const Icon(Icons.message, size: 18),
                    label: const Text('WhatsApp'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    // The invoice form embeds LinkCustomerField, which reads the store
    // from the scope — install it here so the field works even when the
    // page was pushed above the shell's scope.
    return StoreScope(
      store: store,
      child: ListenableBuilder(
        listenable: store,
        builder: (_, _) => DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('New Sale — Invoice'),
              bottom: const TabBar(
                tabs: [
                  Tab(text: 'Invoice'),
                  Tab(text: 'Quick Sale'),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                _invoiceTab(),
                QuickSaleTab(store: store),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// All 7 invoice payment pockets (v16): the six in kMoneyPockets plus
/// 'Bank'. The picked pocket's balance shows under the picker.
const kInvoicePockets = [
  'Cash',
  'Easypaisa',
  'JazzCash',
  'UBL',
  'Bank of Khyber',
  'Bank',
  'Udhar',
];

/// Second step of adding a print line: the rate auto-fills from the
/// Services List, the user types qty/pages and picks Single/Duplex
/// (recorded only, same rate). Total = price × qty, flat. The line's
/// price can still be adjusted on the invoice afterwards (per-invoice
/// only — it never changes the Services List).
class _PrintLineDialog extends StatefulWidget {
  const _PrintLineDialog({required this.serviceName, required this.rate});
  final String serviceName;
  final double rate;

  @override
  State<_PrintLineDialog> createState() => _PrintLineDialogState();
}

class _PrintLineDialogState extends State<_PrintLineDialog> {
  final _qty = TextEditingController(text: '1');
  String _duplex = 'Single';

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  int get _qtyValue => int.tryParse(_qty.text) ?? 0;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.serviceName),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Rate: ${rs(widget.rate)} / page',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const Text(
          'Price auto-fills from Services List — adjust it on the invoice line if needed.',
          style: TextStyle(color: ShopTheme.muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _qty,
          keyboardType: TextInputType.number,
          decoration: Ui.dec('Pages / Quantity'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _duplex,
          decoration: Ui.dec('Single / Duplex (same rate)'),
          items: const [
            DropdownMenuItem(value: 'Single', child: Text('Single')),
            DropdownMenuItem(value: 'Duplex', child: Text('Duplex')),
          ],
          onChanged: (v) => setState(() => _duplex = v ?? 'Single'),
        ),
        const SizedBox(height: 12),
        Text(
          'Total: ${rs(widget.rate * _qtyValue)}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _qtyValue <= 0
            ? null
            : () => Navigator.pop(context, (qty: _qtyValue, duplex: _duplex)),
        child: const Text('Add line'),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Quick Sale — 4 big tiles, small forms, no customer needed
// ---------------------------------------------------------------------------

/// Quick Sale tab of the Invoice page: 4 big tiles. Each tile opens a
/// small form page (via pushStorePage); saving writes Sales records
/// (and the right money movements via the store) so the sale shows in
/// Sales/Invoices history, Printing history, Load records or Online
/// history — then a one-line SnackBar and the form clears.
class QuickSaleTab extends StatelessWidget {
  const QuickSaleTab({super.key, required this.store});
  final ShopStore store;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      (
        'Services',
        Icons.design_services,
        'Quick service sale',
        QuickServiceFormPage(store: store),
      ),
      (
        'Printing',
        Icons.print,
        'Quick print sale',
        QuickPrintFormPage(store: store),
      ),
      (
        'Transactions',
        Icons.account_balance,
        'Send / Withdraw',
        QuickTxnFormPage(store: store),
      ),
      (
        'Load',
        Icons.phone_android,
        'End-of-day load sale',
        QuickLoadFormPage(store: store),
      ),
      (
        'Products',
        Icons.inventory_2,
        'Quick product sale',
        QuickProductFormPage(store: store),
      ),
    ];
    return GridView.count(
      crossAxisCount: 2,
      padding: const EdgeInsets.all(16),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.2,
      children: [
        for (final (label, icon, sub, page) in tiles)
          Card(
            child: InkWell(
              onTap: () => pushStorePage(context, store, page),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 36, color: ShopTheme.navy),
                    const SizedBox(height: 8),
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: ShopTheme.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Quick Sale — Services: pick a non-printing service, qty, total auto.
class QuickServiceFormPage extends StatefulWidget {
  const QuickServiceFormPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<QuickServiceFormPage> createState() => _QuickServiceFormPageState();
}

class _QuickServiceFormPageState extends State<QuickServiceFormPage> {
  String? _service;
  final _qty = TextEditingController(text: '1');
  // Fix 6 — one key per save, regenerated after each successful save,
  // so a double-tap posts the sale once.
  bool _saving = false;
  String _saveKey = ShopStore.newId('save');

  ShopStore get store => widget.store;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = store.nonPrintingServices();
    _service ??= services.firstOrNull?['name'] as String?;
    final svc = services
        .where((s) => (s['name'] as String?) == _service)
        .firstOrNull;
    final price = (svc?['price'] as num?)?.toDouble() ?? 0;
    final qty = int.tryParse(_qty.text) ?? 0;
    final total = price * qty;
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Sale — Services')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _service,
            decoration: Ui.dec('Service'),
            items: [
              for (final s in services)
                DropdownMenuItem(
                  value: s['name'] as String,
                  child: Text(
                    '${s['name']} — ${rs((s['price'] as num?)?.toDouble() ?? 0)}',
                  ),
                ),
            ],
            onChanged: (v) => setState(() => _service = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _qty,
            keyboardType: TextInputType.number,
            decoration: Ui.dec('Quantity'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Text(
            'Total: ${rs(total)}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _service == null || qty <= 0 || _saving
                ? null
                : () async {
                    _saving = true;
                    setState(() {});
                    try {
                      await store.createSale({
                        'type': 'service',
                        'desc': _service,
                        'customer': '',
                        'phone': '',
                        'amount': total,
                        'profit': total,
                        'qty': qty,
                        'payment': 'Cash',
                        'date': Ui.todayKey(),
                        'ts': DateTime.now().millisecondsSinceEpoch,
                      }, idempotencyKey: _saveKey);
                    } finally {
                      if (mounted) setState(() => _saving = false);
                    }
                    if (!mounted) return;
                    Ui.snack(context, 'Service sale saved — ${rs(total)}.');
                    setState(() {
                      _qty.text = '1';
                      _saveKey = ShopStore.newId('save');
                    });
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

/// Quick Sale — Products (web v16b part 2): search/scan a stock product
/// by name or code, price auto-fills from Stock, type qty, total auto,
/// Save. Money goes to the picked pocket + Sales (profit = sell − buy),
/// stock quantity decreases, and the sale appears in Sales/Invoices
/// history. No customer needed. Refuses the sale if qty exceeds stock
/// on hand.
class QuickProductFormPage extends StatefulWidget {
  const QuickProductFormPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<QuickProductFormPage> createState() => _QuickProductFormPageState();
}

class _QuickProductFormPageState extends State<QuickProductFormPage> {
  final _search = TextEditingController();
  final _qty = TextEditingController(text: '1');
  String? _productId;
  String _payment = 'Cash';
  String? _error;
  // Fix 6 — one key per save, regenerated after each successful save.
  bool _saving = false;
  String _saveKey = ShopStore.newId('save');

  ShopStore get store => widget.store;

  @override
  void dispose() {
    _search.dispose();
    _qty.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _product {
    if (_productId == null) return null;
    return store
        .col('stock')
        .where((p) => (p['id'] as String?) == _productId)
        .firstOrNull;
  }

  void _scanProduct() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          onCode: (code) {
            final match = store
                .col('stock')
                .where(
                  (p) =>
                      (p['code'] as String?)?.toUpperCase() ==
                          code.toUpperCase() ||
                      (p['imei'] as String?) == code,
                );
            if (match.isNotEmpty) {
              final p = match.first;
              setState(() {
                _productId = p['id'] as String?;
                _search.text = p['name'] as String? ?? '';
              });
            } else {
              Ui.snack(context, 'No product found for code $code');
            }
          },
        ),
      ),
    );
  }

  /// Scan-Enter (fix 10a): pressing Enter in the search box selects
  /// AND saves at once — qty 1, Cash — when the typed text is an exact
  /// code or leaves a single hit. Anything else just filters the list.
  Future<void> _submitSearch() async {
    final q = _search.text.trim();
    if (q.isEmpty) return;
    final upper = q.toUpperCase();
    final exact = store
        .col('stock')
        .where(
          (p) =>
              (p['code'] as String?)?.toUpperCase() == upper ||
              (p['imei'] as String?) == q,
        )
        .toList();
    final matches = store.col('stock').where((p) {
      final lq = q.toLowerCase();
      return (p['name'] as String? ?? '').toLowerCase().contains(lq) ||
          (p['code'] as String? ?? '').toLowerCase().contains(lq);
    }).toList();
    final hit = exact.isNotEmpty
        ? exact.first
        : (matches.length == 1 ? matches.first : null);
    if (hit == null) {
      setState(() {});
      return;
    }
    setState(() {
      _productId = hit['id'] as String?;
      _search.text = hit['name'] as String? ?? '';
      _qty.text = '1';
      _payment = 'Cash';
    });
    await _save();
  }

  Future<void> _save() async {
    if (_saving) return;
    final p = _product;
    if (p == null) {
      setState(() => _error = 'Pick a product first.');
      return;
    }
    final qty = int.tryParse(_qty.text) ?? 0;
    final onHand = (p['qty'] as num?)?.toInt() ?? 0;
    final sell = (p['sell'] as num?)?.toDouble() ?? 0;
    final buy = (p['buy'] as num?)?.toDouble() ?? 0;
    if (qty <= 0) {
      setState(() => _error = 'Quantity must be at least 1.');
      return;
    }
    if (qty > onHand) {
      setState(
        () => _error =
            'Not enough stock — you have $onHand, you tried to sell $qty.',
      );
      return;
    }
    final total = sell * qty;
    final tp = turnoverProfitFor(
      kind: 'product',
      amount: total,
      buy: buy,
      sell: sell,
      qty: qty,
    );
    if (_payment != 'Cash' && _payment != 'Udhar') {
      await store.addOnlineAccount(_payment);
    }
    _saving = true;
    setState(() {});
    try {
      await store.createSale({
        'type': 'product',
        'desc': p['name'],
        'customer': '',
        'phone': '',
        'amount': tp.turnover,
        'profit': tp.profit,
        'qty': qty,
        'payment': _payment,
        'productId': p['id'],
        'date': Ui.todayKey(),
        'ts': DateTime.now().millisecondsSinceEpoch,
      }, idempotencyKey: _saveKey);
      await store.adjustStock(p['id'] as String, -qty, sold: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    setState(() {
      _error = null;
      _qty.text = '1';
      _saveKey = ShopStore.newId('save');
    });
    Ui.snack(
      context,
      'Product sale saved — ${rs(total)} ($_payment). Stock now ${onHand - qty}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.toLowerCase();
    final matches = store.col('stock').where((p) {
      if (q.isEmpty) return true;
      return (p['name'] as String? ?? '').toLowerCase().contains(q) ||
          (p['code'] as String? ?? '').toLowerCase().contains(q);
    }).toList();
    final p = _product;
    final sell = (p?['sell'] as num?)?.toDouble() ?? 0;
    final onHand = (p?['qty'] as num?)?.toInt() ?? 0;
    final qty = int.tryParse(_qty.text) ?? 0;
    final total = sell * qty;
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Sale — Products')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submitSearch(),
                  textInputAction: TextInputAction.search,
                  decoration: Ui.dec(
                    'Search product / code',
                    hint: 'Type name or AES-1001… (Enter = save at once)',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _scanProduct,
                icon: const Icon(Icons.qr_code_scanner),
                tooltip: 'Scan QR / barcode',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (q.isNotEmpty)
            ...matches
                .take(5)
                .map(
                  (m) => ListTile(
                    leading: const Icon(Icons.inventory_2),
                    title: Text(m['name'] as String? ?? ''),
                    subtitle: Text(
                      '${rs((m['sell'] as num?)?.toDouble() ?? 0)} · Qty ${(m['qty'] as num?) ?? 0}',
                    ),
                    selected: _productId == m['id'],
                    onTap: () => setState(() {
                      _productId = m['id'] as String?;
                      _search.text = m['name'] as String? ?? '';
                    }),
                  ),
                ),
          if (p != null) ...[
            const SizedBox(height: 8),
            Text(
              '${p['name']} — ${rs(sell)} · In stock: $onHand',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text(
              'Price auto-fills from Stock.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _qty,
              keyboardType: TextInputType.number,
              decoration: Ui.dec('Quantity'),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 12),
            Text(
              'Total: ${rs(total)}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            if (qty > onHand)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Not enough stock — you have $onHand, you tried to sell $qty.',
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _payment,
              decoration: Ui.dec('Payment method'),
              items: [
                for (final pay in kInvoicePockets)
                  DropdownMenuItem(value: pay, child: Text(pay)),
              ],
              onChanged: (v) => setState(() => _payment = v ?? 'Cash'),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            FilledButton(
              onPressed: qty <= 0 || qty > onHand ? null : _save,
              child: const Text('Save'),
            ),
          ] else
            Ui.empty('Search or scan a stock product above.'),
        ],
      ),
    );
  }
}

/// Quick Sale — Printing: pick a Printing-category service (grouped
/// Photo / Colour / B&W), qty/pages, total auto (flat rate from the
/// Services List). Saves a Sales record AND a Printing history row.
class QuickPrintFormPage extends StatefulWidget {
  const QuickPrintFormPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<QuickPrintFormPage> createState() => _QuickPrintFormPageState();
}

class _QuickPrintFormPageState extends State<QuickPrintFormPage> {
  String? _service;
  final _qty = TextEditingController(text: '1');
  // Fix 6 — one key per save, regenerated after each successful save.
  bool _saving = false;
  String _saveKey = ShopStore.newId('save');

  ShopStore get store => widget.store;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = store.printingServices();
    _service ??= services.firstOrNull?['name'] as String?;
    final rate = _service == null ? 0.0 : store.printRateForService(_service!);
    final qty = int.tryParse(_qty.text) ?? 0;
    final total = rate * qty;
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Sale — Printing')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _service,
            decoration: Ui.dec('Printing service'),
            items: [
              for (final group in _printGroupOrder)
                for (final s in services.where(
                  (s) =>
                      store.printGroupOf(s['name'] as String? ?? '') == group,
                ))
                  DropdownMenuItem(
                    value: s['name'] as String,
                    child: Text(
                      '${_printGroupLabel(group)} — ${s['name']} · '
                      '${rs(store.printRateForService(s['name'] as String? ?? ''))} / page',
                    ),
                  ),
            ],
            onChanged: (v) => setState(() => _service = v),
          ),
          const SizedBox(height: 8),
          Text(
            'Rate: ${rs(rate)} / page (from Services List — read-only)',
            style: const TextStyle(color: ShopTheme.muted),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _qty,
            keyboardType: TextInputType.number,
            decoration: Ui.dec('Pages / Quantity'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Text(
            'Total: ${rs(total)}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _service == null || qty <= 0 || _saving
                ? null
                : () async {
                    final date = Ui.todayKey();
                    final now = DateTime.now().millisecondsSinceEpoch;
                    _saving = true;
                    setState(() {});
                    try {
                      await store.createSale({
                        'type': 'printing',
                        'desc': '$_service × $qty',
                        'customer': '',
                        'phone': '',
                        'amount': total,
                        'profit': total,
                        'qty': qty,
                        'payment': 'Cash',
                        'date': date,
                        'ts': now,
                      }, idempotencyKey: _saveKey);
                      await store.add('printing', {
                        'ptype': _service,
                        'desc': '$_service × $qty',
                        'pages': qty,
                        'customer': '',
                        'phone': '',
                        'kind': 'small',
                        'status': 'Done',
                        'payment': 'Cash',
                        'amount': total,
                        'date': date,
                        'ts': now,
                      });
                    } finally {
                      if (mounted) setState(() => _saving = false);
                    }
                    if (!mounted) return;
                    Ui.snack(context, 'Printing sale saved — ${rs(total)}.');
                    setState(() {
                      _qty.text = '1';
                      _saveKey = ShopStore.newId('save');
                    });
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

/// Quick Sale — Transactions: pick the account FIRST (balance shown),
/// then Send / Withdraw, amount, fee auto (Send 10/1,000, Withdraw
/// 20/1,000 — the fee field is editable for display; the shop's online
/// rates decide the fee the store charges). Over-balance Sends are
/// refused by the store with its exact message — nothing is saved.
class QuickTxnFormPage extends StatefulWidget {
  const QuickTxnFormPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<QuickTxnFormPage> createState() => _QuickTxnFormPageState();
}

class _QuickTxnFormPageState extends State<QuickTxnFormPage> {
  String _account = 'Easypaisa';
  String _kind = 'send';
  final _amount = TextEditingController();
  final _fee = TextEditingController(text: '0');
  bool _feeEdited = false;
  String? _error;

  ShopStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _amount.addListener(_syncAutoFee);
  }

  /// Keep the fee field on the auto value (the shop's ONE online rate
  /// store, etRates — Send 10 / Withdraw 20 per Rs 1,000 by default)
  /// until the user edits it by hand.
  void _syncAutoFee() {
    if (_feeEdited) return;
    final auto = _autoFee.toStringAsFixed(0);
    if (_fee.text != auto) {
      _fee.text = auto;
      _fee.selection = TextSelection.collapsed(offset: _fee.text.length);
    }
  }

  @override
  void dispose() {
    _amount.removeListener(_syncAutoFee);
    _amount.dispose();
    _fee.dispose();
    super.dispose();
  }

  double get _amountValue => double.tryParse(_amount.text) ?? 0;

  double get _autoFee {
    // ONE fee store (fix 4): the auto fee reads etRates, never a
    // hardcoded pair.
    final rate = store.etRateFor(_kind);
    return onlineFeeFor(_amountValue, rate);
  }

  /// The fee shown in the effects line: the user's edit when present,
  /// otherwise the auto fee.
  double get _feeValue => double.tryParse(_fee.text) ?? _autoFee;

  @override
  Widget build(BuildContext context) {
    final accounts = [
      for (final a in store.col('onlineAccounts')) a['name'] as String,
      if (!store
          .col('onlineAccounts')
          .any((a) => (a['name'] as String?) == 'Bank'))
        'Bank',
    ];
    if (!accounts.contains(_account)) _account = accounts.first;
    final balance = store.onlineBalance(_account);
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Sale — Transactions')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _account,
            decoration: Ui.dec('Account (only this one moves)'),
            items: [
              for (final a in accounts)
                DropdownMenuItem(value: a, child: Text(a)),
            ],
            onChanged: (v) => setState(() => _account = v ?? 'Easypaisa'),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '$_account balance: ${rs(balance)}',
              style: const TextStyle(color: ShopTheme.muted),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final k in ['send', 'withdraw'])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(k == 'send' ? 'Send' : 'Withdraw'),
                    selected: _kind == k,
                    onSelected: (_) {
                      setState(() {
                        _kind = k;
                        _feeEdited = false;
                      });
                      _syncAutoFee();
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            decoration: Ui.dec('Amount (Rs)'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Ui.amountChips(_amount, onPick: () => setState(() {})),
          const SizedBox(height: 8),
          TextField(
            controller: _fee,
            keyboardType: TextInputType.number,
            decoration: Ui.dec(
              'Fee (Rs) — auto ${store.etRateFor(_kind).toStringAsFixed(0)} / 1,000',
            ),
            onChanged: (_) => setState(() => _feeEdited = true),
          ),
          if (_amountValue > 0)
            Builder(
              builder: (_) {
                final effects = onlineTxnEffects(
                  kind: _kind,
                  amount: _amountValue,
                  fee: _feeValue,
                );
                String signed(double v) => '${v < 0 ? '−' : '+'}${rs(v.abs())}';
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _kind == 'send'
                        ? 'Send ${rs(_amountValue)} from $_account · Fee ${rs(_feeValue)} · $_account ${signed(effects.accountDelta)} · Cash ${signed(effects.cashDelta)}'
                        : 'Withdraw ${rs(_amountValue)} to $_account · Fee ${rs(_feeValue)} · $_account ${signed(effects.accountDelta)} · Cash ${signed(effects.cashDelta)}',
                    style: const TextStyle(color: ShopTheme.muted),
                  ),
                );
              },
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _amountValue <= 0
                ? null
                : () async {
                    setState(() => _error = null);
                    try {
                      // 'Bank' has no seeded account row — create it
                      // first (no-op when it exists) so the money
                      // counts in the Online total.
                      await store.addOnlineAccount(_account);
                      final fee = await store.recordOnlineTxn(
                        account: _account,
                        kind: _kind,
                        amount: _amountValue,
                      );
                      if (!mounted) return;
                      Ui.snack(
                        context,
                        'Saved — ${_kind == 'send' ? 'Sent' : 'Withdrawn'} '
                        '${rs(_amountValue)} via $_account (fee ${rs(fee)}).',
                      );
                      setState(() {
                        _amount.clear();
                        _feeEdited = false;
                      });
                    } on StateError catch (e) {
                      setState(() => _error = e.message);
                      Ui.snack(context, e.message);
                    } catch (e) {
                      setState(() => _error = '$e');
                    }
                  },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

/// Quick Sale — Load: company, Load Sold Today, Commission Earned, live
/// maths (Sold 2500, Commission 200 → Deducted 2300, Load −2300,
/// Cash +2500, Profit +200). Commission > Sold is refused.
class QuickLoadFormPage extends StatefulWidget {
  const QuickLoadFormPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<QuickLoadFormPage> createState() => _QuickLoadFormPageState();
}

class _QuickLoadFormPageState extends State<QuickLoadFormPage> {
  String _company = 'Zong';
  final _sold = TextEditingController();
  final _commission = TextEditingController();
  String? _error;

  ShopStore get store => widget.store;

  @override
  void dispose() {
    _sold.dispose();
    _commission.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sold = double.tryParse(_sold.text) ?? 0;
    final commission = double.tryParse(_commission.text) ?? 0;
    final math = sellLoadSimpleMath(
      sold: sold,
      commission: commission,
      loadBalance: store.loadBalance(_company),
    );
    final hint = (sold > 0 || commission > 0)
        ? validateSellLoadSimple(sold: sold, commission: commission)
        : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Sale — Load')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _company,
            decoration: Ui.dec('Company sold (deducted from)'),
            items: [
              for (final c in kLoadCompanies)
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _company = v ?? 'Zong'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _sold,
            keyboardType: TextInputType.number,
            decoration: Ui.dec('Load Sold Today (Rs)'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Ui.amountChips(_sold, onPick: () => setState(() {})),
          const SizedBox(height: 8),
          TextField(
            controller: _commission,
            keyboardType: TextInputType.number,
            decoration: Ui.dec('Commission Earned (Rs)'),
            onChanged: (_) => setState(() {}),
          ),
          if (sold > 0 || commission > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Deducted = Sold − Commission = ${rs(math.deducted)} · '
                '$_company load ${rs(store.loadBalance(_company))} '
                '− ${rs(math.deducted)} = ${rs(math.remainingLoad)} left · '
                'Cash +${rs(sold)} · Profit +${rs(commission)}',
                style: const TextStyle(color: ShopTheme.green),
              ),
            ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(hint, style: const TextStyle(color: Colors.red)),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              final err = await store.sellLoadSimple(
                company: _company,
                sold: sold,
                commission: commission,
              );
              if (!mounted) return;
              if (err != null) {
                setState(() => _error = err);
                return;
              }
              Ui.snack(
                context,
                'End-of-day load sale saved — Deducted '
                '${rs(math.deducted)}, Cash +${rs(sold)}, '
                'Profit +${rs(commission)}.',
              );
              setState(() {
                _error = null;
                _sold.clear();
                _commission.clear();
              });
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Invoices history — by date / customer / invoice number
// ---------------------------------------------------------------------------

class InvoicesPage extends StatefulWidget {
  const InvoicesPage({super.key, this.store});

  /// Explicit store — Home shortcuts push this page above the shell's
  /// StoreScope, so the store must travel with the page. Null falls back
  /// to the nearest scope (or the last installed store).
  final ShopStore? store;

  @override
  State<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends State<InvoicesPage> {
  final _q = TextEditingController();
  // Phase 4.1 — date filter (default today).
  DateTime _date = Ui.nowPk();
  // v16.1b — month view: the boxes are MONTH totals but the table is
  // TODAY only. The toggle shows the whole month; every row is
  // clickable: tap it and the date filter jumps to that day. Picking a
  // date (or Today) leaves month view and shows that day.
  bool _monthView = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? _store(context);
    final q = _q.text.toLowerCase();
    final dateKey = Ui.dateKeyOf(_date);
    final monthKey = Ui.monthKey();
    final monthInvoices = store
        .col('invoices')
        .where((i) => ((i['date'] as String?) ?? '').startsWith(monthKey))
        .toList();
    final rows =
        (_monthView
              ? monthInvoices
              : store.col('invoices').where((i) {
                  if ((i['date'] as String?) != dateKey) return false;
                  if (q.isEmpty) return true;
                  return ((i['number'] as String?) ?? '')
                          .toLowerCase()
                          .contains(q) ||
                      ((i['customer'] as String?) ?? '').toLowerCase().contains(
                        q,
                      ) ||
                      ((i['date'] as String?) ?? '').contains(q);
                }).toList())
          ..sort((a, b) {
            if (_monthView) {
              final byDate = ((b['date'] as String?) ?? '').compareTo(
                (a['date'] as String?) ?? '',
              );
              if (byDate != 0) return byDate;
            }
            return ((b['ts'] as num?) ?? 0).compareTo((a['ts'] as num?) ?? 0);
          });
    return ListenableBuilder(
      listenable: store,
      builder: (_, _) => Scaffold(
        appBar: AppBar(title: const Text('Invoices')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: DateFilterBar(
                dateKey: dateKey,
                onPick: (d) => setState(() {
                  _date = d;
                  _monthView = false;
                }),
              ),
            ),
            // Month boxes — v16.1b: dynamic range label, tap to open
            // the month list.
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  for (final (label, value, color) in [
                    (
                      'Month Revenue · ${Ui.monthRangeLabel()}',
                      store.monthRevenue(),
                      ShopTheme.navy,
                    ),
                    (
                      'Month Turnover · ${Ui.monthRangeLabel()}',
                      store.monthTurnover(),
                      const Color(0xFF7C3AED),
                    ),
                    (
                      'Month Profit · ${Ui.monthRangeLabel()}',
                      store.monthProfit(),
                      ShopTheme.green,
                    ),
                  ])
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _monthView = true),
                        borderRadius: BorderRadius.circular(8),
                        child: Card(
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                Text(
                                  rs(value),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: color,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _monthView = !_monthView),
                  child: Text(
                    _monthView
                        ? 'Showing this month\'s sales (${monthInvoices.length}) — tap a row to jump to that day. Show today only ↑'
                        : 'Show this month\'s sales (${monthInvoices.length}) ↓ — the boxes above are this month\'s totals; the list below is today only.',
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _q,
                decoration: Ui.dec(
                  'Search by invoice no. / customer / date',
                  hint: 'INV-2026-12-11-001',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? Ui.empty(
                      q.isEmpty
                          ? _monthView
                                ? 'No invoices this month'
                                : 'No invoices on this date'
                          : 'No invoices match this search on this date.',
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (ctx, i) {
                        final inv = rows[i];
                        final due = (inv['due'] as num?)?.toDouble() ?? 0;
                        // v16.1d: each row shows its saved time under
                        // its date; no saved time → date only.
                        final savedTime = Ui.pkTimeOfTs(
                          (inv['ts'] as num?)?.toInt(),
                        );
                        final dateText = savedTime.isEmpty
                            ? (inv['date'] as String? ?? '')
                            : '${inv['date'] ?? ''} · $savedTime';
                        return ListTile(
                          leading: const Icon(Icons.receipt_long),
                          title: Text(inv['number'] as String? ?? ''),
                          subtitle: Text(
                            '${inv['customer'] ?? 'Walk-in'} · '
                            '$dateText · ${inv['pocket'] ?? ''}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    rs((inv['total'] as num?)?.toDouble() ?? 0),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (due > 0)
                                    Text(
                                      'Due ${rs(due)}',
                                      style: const TextStyle(
                                        color: ShopTheme.orange,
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
                                  'invoices',
                                  inv['id'] as String,
                                ),
                              ),
                            ],
                          ),
                          onTap: _monthView
                              ? () => setState(() {
                                  _date = Ui.dateOfKey(
                                    (inv['date'] as String?) ?? dateKey,
                                  );
                                  _monthView = false;
                                })
                              : () => _showInvoice(context, store, inv),
                        );
                      },
                    ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () =>
              pushStorePage(context, store, InvoicePage(store: store)),
          tooltip: 'New Sale (Invoice)',
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  Future<void> _showInvoice(
    BuildContext context,
    ShopStore store,
    Map<String, dynamic> inv,
  ) async {
    final lines = (inv['lines'] as List?) ?? [];
    final text = StringBuffer()
      ..writeln('Afzal E Services — Invoice ${inv['number']}')
      ..writeln(
        'Date: ${inv['date']} · Customer: ${inv['customer'] ?? 'Walk-in'}',
      )
      ..writeln('--------------------------------');
    for (final l in lines) {
      final m = Map<String, dynamic>.from(l as Map);
      text.writeln(
        '${m['name']} × ${m['qty']} — ${rs((m['total'] as num?)?.toDouble() ?? 0)}',
      );
    }
    text
      ..writeln('--------------------------------')
      ..writeln('Total: ${rs((inv['total'] as num?)?.toDouble() ?? 0)}')
      ..writeln('Paid: ${rs((inv['paid'] as num?)?.toDouble() ?? 0)}')
      ..writeln('Balance Due: ${rs((inv['due'] as num?)?.toDouble() ?? 0)}')
      ..writeln(
        'Afzal E Services, Near NADRA, Garhi Kapoora, Mardan — 03161185662',
      );
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(inv['number'] as String? ?? 'Invoice'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Customer: ${inv['customer'] ?? 'Walk-in'}'),
              Text(
                // v16.1d: saved invoice date + current PKT time.
                'Date: ${inv['date'] ?? ''} · ${Ui.pkTimeStr()} · Pocket: ${inv['pocket'] ?? ''}',
              ),
              const Divider(),
              ...lines.map((l) {
                final m = Map<String, dynamic>.from(l as Map);
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Text('${m['name']} × ${m['qty']}')),
                    Text(rs((m['total'] as num?)?.toDouble() ?? 0)),
                  ],
                );
              }),
              const Divider(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Total'),
                  Text(
                    rs((inv['total'] as num?)?.toDouble() ?? 0),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Paid now'),
                  Text(rs((inv['paid'] as num?)?.toDouble() ?? 0)),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Balance Due'),
                  Text(
                    rs((inv['due'] as num?)?.toDouble() ?? 0),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await SharePlus.instance.share(
                ShareParams(text: text.toString()),
              );
            },
            icon: const Icon(Icons.share),
            label: const Text('Share / Print'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Customer Profile — one khata across all categories
// ---------------------------------------------------------------------------

class CustomerProfilePage extends StatelessWidget {
  const CustomerProfilePage({super.key, required this.customerId, this.store});
  final String customerId;

  /// Explicit store — pushed from CustomersPage, above the shell's
  /// StoreScope, so the store must travel with the page. Null falls back
  /// to the nearest scope (or the last installed store).
  final ShopStore? store;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? _store(context);
    return ListenableBuilder(
      listenable: store,
      builder: (_, _) {
        final profile = store.customerProfile(customerId);
        if (profile.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('Customer')),
            body: Ui.empty('Customer not found.'),
          );
        }
        final c = profile['customer'] as Map<String, dynamic>;
        final spent = profile['spent'] as Map<String, double>;
        final due = (profile['balanceDue'] as num?)?.toDouble() ?? 0;
        final phone = (c['phone'] as String?) ?? '';
        return Scaffold(
          appBar: AppBar(title: Text(c['name'] as String? ?? 'Customer')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c['name'] as String? ?? '',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (phone.isNotEmpty) Text('Phone: $phone'),
                      if ((c['address'] as String? ?? '').isNotEmpty)
                        Text('Address: ${c['address']}'),
                      Text('Last visit: ${profile['lastVisit']}'),
                      Text('Pending jobs: ${profile['pendingJobs']}'),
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
                        'Total spent — by category',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      ...spent.entries.map(
                        (e) => Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [Text(e.key), Text(rs(e.value))],
                        ),
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total spent',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            rs(
                              (profile['totalSpent'] as num?)?.toDouble() ?? 0,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Balance Due (ONE total, all categories)',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            rs(due),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: due > 0
                                  ? ShopTheme.orange
                                  : ShopTheme.green,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: due <= 0
                          ? null
                          : () async {
                              final amt = await Ui.moneyPrompt(
                                context,
                                title: 'Pay Udhar — collect payment',
                                initial: due,
                                fullAmount: due,
                              );
                              if (amt == null) return;
                              final remaining = await store.payUdhar(
                                customerId,
                                amt,
                              );
                              if (context.mounted) {
                                Ui.snack(
                                  context,
                                  'Collected ${rs(amt)} — balance due now '
                                  '${rs(remaining)}.',
                                );
                              }
                            },
                      child: const Text('Pay Udhar (collect)'),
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
                                  'Assalam-o-Alaikum ${c['name']}! Aap ka '
                                  '${rs(due)} balance baaqi hai — Afzal E '
                                  'Services, Mardan.',
                                ),
                              );
                              if (await canLaunchUrl(uri)) {
                                await launchUrl(uri);
                              }
                            },
                      icon: const Icon(Icons.message),
                      label: const Text('WhatsApp'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
