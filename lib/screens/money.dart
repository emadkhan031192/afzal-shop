import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/logic.dart';
import '../core/money.dart';
import '../core/printing_rates.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/date_filter.dart';
import '../widgets/store_scope.dart';
import '../widgets/thank_you.dart';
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
  DateTime _date = DateTime.now();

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
                      trailing: Text(
                        rs(
                          ((t['kind'] == 'buy' ? t['worth'] : t['given'])
                                      as num?)
                                  ?.toDouble() ??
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
    final rates = Map<String, dynamic>.from(
      (store.money['onlineRates'] as Map?) ?? {'send': 10.0, 'withdraw': 20.0},
    );
    final sendRate = (rates['send'] as num?)?.toDouble() ?? 10;
    final withdrawRate = (rates['withdraw'] as num?)?.toDouble() ?? 20;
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
                      trailing: Column(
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

class InvoicePage extends StatefulWidget {
  const InvoicePage({super.key, this.store});

  /// Explicit store — Home shortcuts / Sell / Invoices push this page
  /// above the shell's StoreScope, so the store must travel with the
  /// page. Null falls back to the nearest scope (or the last installed
  /// store).
  final ShopStore? store;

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
  String? _error;

  ShopStore get store => widget.store ?? _store(context);

  double get _total => _lines.fold(0.0, (a, l) => a + l.total);
  double get _paidNow => double.tryParse(_paid.text) ?? 0;
  double get _due => (_total - _paidNow).clamp(0, double.infinity);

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

  Future<void> _addPrintingLine() async {
    final type = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Printing type'),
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
    final kind = printKindForType(type);
    if (kind != null) {
      final pages = await Ui.moneyPrompt(
        context,
        title: 'Pages — $type',
        initial: 1,
      );
      if (pages == null) return;
      final flat = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Same rate for all pages?'),
          content: const Text(
            'OFF = tiered (first 5 pages at tier 1, rest at tier 2). '
            'ON = every page at the first-tier rate.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Tiered (OFF)'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Flat (ON)'),
            ),
          ],
        ),
      );
      final source = await showDialog<PrintSource>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Source'),
          children: [
            for (final s in PrintSource.values)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, s),
                child: Text(s.label),
              ),
          ],
        ),
      );
      final price = computePrintPrice(
        kind: kind,
        pages: pages.toInt(),
        flatRate: flat ?? false,
        rates: store.printRateCard,
        source: source ?? PrintSource.walkIn,
      );
      setState(() {
        _lines.add(
          InvoiceLine(
            kind: 'printing',
            name: '$type × ${price.pages} pages',
            price: price.total,
          ),
        );
      });
      return;
    }
    final rate = otherPrintRate(
      type: type,
      storedRates: store.printRates,
      bwTier1: store.printRateCard.bwTier1,
    );
    final qty = await Ui.moneyPrompt(
      context,
      title: 'Quantity — $type',
      initial: 1,
    );
    if (qty == null) return;
    setState(() {
      _lines.add(
        InvoiceLine(
          kind: 'printing',
          name: type,
          price: rate,
          qty: qty.toInt(),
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
          for (final s in store.services)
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

  Future<void> _save() async {
    setState(() => _error = null);
    if (_lines.isEmpty) {
      setState(() => _error = 'Add at least one line first.');
      return;
    }
    if (_paidNow > _total + 0.01) {
      setState(
        () => _error =
            'Paid now (${rs(_paidNow)}) is more than the total '
            '(${rs(_total)}).',
      );
      return;
    }
    try {
      final number = await store.createInvoice(
        lines: List.of(_lines),
        paidNow: _paidNow,
        pocket: _pocket,
        customer: _customer.text.trim(),
        phone: _phone.text.trim(),
        address: _address.text.trim(),
      );
      if (!mounted) return;
      final customer = _customer.text.trim();
      final paid = _due <= 0;
      setState(() {
        _lines.clear();
        _paid.clear();
      });
      Ui.snack(
        context,
        paid
            ? 'Invoice $number saved — Paid.'
            : 'Invoice $number saved — balance due ${rs(_due)} (Khata).',
      );
      if (paid && customer.isNotEmpty) {
        await showThankYou(
          context,
          store,
          orderId: number,
          customerName: customer,
          orderNo: number,
          total: _total,
          phone: _phone.text.trim(),
        );
      }
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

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
        builder: (_, _) => Scaffold(
          appBar: AppBar(title: const Text('New Sale — Invoice')),
          // Phase 4.1 — the total + Save bar is STICKY at the bottom, so it
          // is visible without scrolling past the whole form.
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      'Next invoice: ${store.nextInvoiceNumberForToday()}',
                      style: const TextStyle(color: ShopTheme.muted),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Walk-in or link a customer',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    LinkCustomerField(nameCtrl: _customer, phoneCtrl: _phone),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _address,
                      decoration: Ui.dec('Customer address (optional)'),
                    ),
                    const Divider(height: 32),
                    const Text(
                      'Lines — stock, printing and service in ONE invoice',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Text(
                      'Load and Online are NOT invoice lines — use the Load and '
                      'Online Accounts screens for those.',
                      style: TextStyle(color: ShopTheme.muted, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          label: const Text('Stock (scan / pick)'),
                          onPressed: _addStockLine,
                        ),
                        ActionChip(
                          label: const Text('Printing'),
                          onPressed: _addPrintingLine,
                        ),
                        ActionChip(
                          label: const Text('Service'),
                          onPressed: _addServiceLine,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_lines.isEmpty)
                      Ui.empty(
                        'No lines yet — add stock, printing or a service.',
                      )
                    else
                      ..._lines.asMap().entries.map(
                        (e) => ListTile(
                          title: Text(e.value.name),
                          subtitle: Text(
                            '${e.value.kind} · ${rs(e.value.price)} × ${e.value.qty}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                rs(e.value.total),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.remove_circle_outline),
                                onPressed: () =>
                                    setState(() => _lines.removeAt(e.key)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const Divider(),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _pocket,
                      decoration: Ui.dec('Payment pocket'),
                      items: [
                        for (final p in kMoneyPockets)
                          DropdownMenuItem(value: p, child: Text(p)),
                      ],
                      onChanged: (v) => setState(() => _pocket = v ?? 'Cash'),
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
                            color: _due > 0
                                ? ShopTheme.orange
                                : ShopTheme.green,
                          ),
                        ),
                      ],
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _save,
                        icon: const Icon(Icons.receipt_long),
                        label: const Text('Save Invoice'),
                      ),
                    ),
                  ],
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
  DateTime _date = DateTime.now();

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
    final rows =
        store.col('invoices').where((i) {
          if ((i['date'] as String?) != dateKey) return false;
          if (q.isEmpty) return true;
          return ((i['number'] as String?) ?? '').toLowerCase().contains(q) ||
              ((i['customer'] as String?) ?? '').toLowerCase().contains(q) ||
              ((i['date'] as String?) ?? '').contains(q);
        }).toList()..sort(
          (a, b) => ((b['ts'] as num?) ?? 0).compareTo((a['ts'] as num?) ?? 0),
        );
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
                onPick: (d) => setState(() => _date = d),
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
                          ? 'No invoices on this date'
                          : 'No invoices match this search on this date.',
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (ctx, i) {
                        final inv = rows[i];
                        final due = (inv['due'] as num?)?.toDouble() ?? 0;
                        return ListTile(
                          leading: const Icon(Icons.receipt_long),
                          title: Text(inv['number'] as String? ?? ''),
                          subtitle: Text(
                            '${inv['customer'] ?? 'Walk-in'} · '
                            '${inv['date'] ?? ''} · ${inv['pocket'] ?? ''}',
                          ),
                          trailing: Column(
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
                          onTap: () => _showInvoice(context, store, inv),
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
                'Date: ${inv['date'] ?? ''} · Pocket: ${inv['pocket'] ?? ''}',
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
