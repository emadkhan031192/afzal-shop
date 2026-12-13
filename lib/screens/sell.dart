import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/store_scope.dart';
import '../widgets/thank_you.dart';
import 'money.dart';

/// Full-screen QR / barcode scanner. Calls [onCode] once with the first
/// code detected, then pops.
class ScanPage extends StatelessWidget {
  const ScanPage({super.key, required this.onCode});
  final void Function(String code) onCode;

  @override
  Widget build(BuildContext context) {
    var handled = false;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan QR / Barcode')),
      body: MobileScanner(
        onDetect: (capture) {
          if (handled) return;
          final code = capture.barcodes.firstOrNull?.rawValue;
          if (code == null || code.isEmpty) return;
          handled = true;
          onCode(code);
          Navigator.pop(context);
        },
      ),
    );
  }
}

/// Sell / Quick Sale screen.
///
/// Cart rows can be products (scanned or searched), services, printing,
/// recharge or online transactions. Saving creates sale record(s), deducts
/// stock, updates the customer, and — when a service item is not fully
/// paid — creates a Pending order and auto-adds a to-do.
class SellScreen extends StatefulWidget {
  const SellScreen({super.key, required this.store});
  final ShopStore store;

  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  final List<Map<String, dynamic>> _cart = [];
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _search = TextEditingController();
  String _payment = 'Cash';
  double _advance = 0;
  double _discount = 0;
  // "Save this customer permanently" — ticked by default; untick for a
  // one-time walk-in customer whose details should NOT be kept.
  bool _saveCustomer = true;
  // Fix 6 — double-save guard: the Save button is disabled while a
  // save is in flight, so a double-tap cannot post the cart twice.
  bool _saving = false;
  // Filled when a suggestion is tapped: balance due / total spent / last
  // visit of the matched permanent customer.
  String? _customerInfo;

  ShopStore get store => widget.store;

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _address.dispose();
    _search.dispose();
    super.dispose();
  }

  double get _subtotal => _cart.fold(
    0,
    (a, e) =>
        a +
        ((e['price'] as num?)?.toDouble() ?? 0) *
            ((e['qty'] as num?)?.toInt() ?? 1),
  );
  double get _total => (_subtotal - _discount).clamp(0, double.infinity);
  double get _balance => (_total - _advance).clamp(0, double.infinity);

  void _addRow(Map<String, dynamic> row) {
    setState(() {
      final i = _cart.indexWhere(
        (e) => e['kind'] == row['kind'] && e['name'] == row['name'],
      );
      if (i >= 0 && row['kind'] == 'product') {
        _cart[i]['qty'] = ((_cart[i]['qty'] as int?) ?? 1) + 1;
      } else {
        _cart.add(row);
      }
    });
  }

  void _scanToCart() {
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
              _addRow({
                'kind': 'product',
                'name': p['name'],
                'price': (p['sell'] as num?)?.toDouble() ?? 0.0,
                'buy': (p['buy'] as num?)?.toDouble() ?? 0.0,
                'qty': 1,
                'productId': p['id'],
              });
              Ui.snack(context, 'Added ${p['name']}');
            } else {
              Ui.snack(context, 'No product found for code $code');
            }
          },
        ),
      ),
    );
  }

  Future<void> _pickService() async {
    final svc = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Add service'),
        children: [
          for (final s in store.nonPrintingServices())
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Text(s['name'] as String),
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
    _addRow({'kind': 'service', 'name': svc['name'], 'price': price, 'qty': 1});
  }

  /// Flat print pricing from the Services List (Printing category):
  /// Total = price × qty. No tiers, no flat-rate switch.
  Future<void> _pickPrinting() async {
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
          for (final group in ['Photo', 'Colour', 'B&W']) ...[
            if (services.any(
              (s) => store.printGroupOf(s['name'] as String? ?? '') == group,
            ))
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                child: Text(
                  group == 'B&W' ? 'Black & White' : group,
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
        ],
      ),
    );
    if (picked == null) return;
    final rate = store.printRateForService(picked);
    final qty = await Ui.moneyPrompt(
      context,
      title: 'Pages / Quantity — $picked (${rs(rate)} / page)',
      initial: 1,
    );
    if (qty == null) return;
    _addRow({
      'kind': 'printing',
      'name': picked,
      'price': rate,
      'qty': qty.toInt(),
    });
    if (rate == 0) {
      Ui.snack(context, 'Rate for $picked is Rs 0 — set it in Services List.');
    }
  }

  Future<void> _pickRecharge() async {
    final company = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Mobile company'),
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
    final amount = await Ui.moneyPrompt(
      context,
      title: 'Recharge amount — $company',
    );
    if (amount == null) return;
    _addRow({
      'kind': 'recharge',
      'name': '$company Recharge',
      'price': amount,
      'qty': 1,
      'ratePer1000': 10.0,
    });
  }

  Future<void> _pickOnline() async {
    final provider = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Provider'),
        children: [
          for (final p in [
            'Easypaisa',
            'JazzCash',
            'UBL',
            'Bank of Khyber',
            'Bank',
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text(p),
            ),
        ],
      ),
    );
    if (provider == null) return;
    final type = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Send or Withdraw?'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'send'),
            child: const Text('Send'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'withdraw'),
            child: const Text('Withdraw'),
          ),
        ],
      ),
    );
    if (type == null) return;
    final amount = await Ui.moneyPrompt(
      context,
      title: '$provider — ${type == 'send' ? 'Send' : 'Withdraw'} amount',
    );
    if (amount == null) return;
    final rate = type == 'send'
        ? (store.etRates['send'] as num?)?.toDouble() ?? 10
        : (store.etRates['withdraw'] as num?)?.toDouble() ?? 20;
    _addRow({
      'kind': 'online',
      'name': '$provider ${type == 'send' ? 'Send' : 'Withdraw'}',
      'price': amount,
      'qty': 1,
      'ratePer1000': rate,
    });
  }

  Future<void> _saveSale() async {
    if (_saving) return;
    _saving = true;
    setState(() {});
    try {
      await _saveSaleInner();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveSaleInner() async {
    if (_cart.isEmpty) {
      Ui.snack(context, 'Cart is empty.');
      return;
    }
    // Same as the invoice page: make sure an online pocket has an
    // account row, or money paid into it would not count in the
    // Online total ('Bank' has no seeded row).
    if (_payment != 'Cash' && _payment != 'Udhar') {
      await store.addOnlineAccount(_payment);
    }
    final customer = _customer.text.trim();
    final phone = _phone.text.trim();
    final date = Ui.todayKey();
    final now = DateTime.now().millisecondsSinceEpoch;
    String? orderId;
    var hasService = false;

    for (final item in _cart) {
      final kind = item['kind'] as String;
      final qty = (item['qty'] as num?)?.toInt() ?? 1;
      final price = (item['price'] as num?)?.toDouble() ?? 0;
      final amount = price * qty;
      final tp = turnoverProfitFor(
        kind: kind,
        amount: amount,
        buy: (item['buy'] as num?)?.toDouble() ?? 0,
        sell: price,
        qty: qty,
        ratePer1000: (item['ratePer1000'] as num?)?.toDouble() ?? 10,
      );
      // v1.1.0+9: a Quick Sale product stamps its stock link on the
      // sale record — without productId/items[], deleting it could
      // never put the qty back into Stock (customer return).
      final saleMap = <String, dynamic>{
        'type': kind,
        'desc': item['name'],
        'customer': customer,
        'phone': phone,
        'amount': tp.turnover,
        'profit': tp.profit,
        'qty': qty,
        'payment': _payment,
        'date': date,
        'ts': now,
      };
      if (kind == 'product' && item['productId'] != null) {
        saleMap['productId'] = item['productId'];
        saleMap['items'] = [
          {
            'id': item['productId'],
            'name': item['name'],
            'price': price,
            'buy': (item['buy'] as num?)?.toDouble() ?? 0,
            'qty': qty,
            'cat': 'product',
          },
        ];
      }
      await store.createSale(saleMap);
      if (kind == 'product' && item['productId'] != null) {
        await store.adjustStock(item['productId'] as String, -qty, sold: true);
      }
      if (kind == 'service' || kind == 'printing') hasService = true;
      if (kind == 'online') {
        await store.add('etxns', {
          'provider': (item['name'] as String).split(' ').first,
          'type': (item['name'] as String).contains('Withdraw')
              ? 'withdraw'
              : 'send',
          'amount': amount,
          'commission': tp.profit,
          'customer': customer,
          'phone': phone,
          'date': date,
          'ts': now,
        });
      }
      if (kind == 'recharge') {
        await store.add('printing', {
          'ptype': 'Recharge',
          'desc': item['name'],
          'customer': customer,
          'phone': phone,
          'amount': amount,
          'date': date,
          'ts': now,
        });
      }
    }

    final paid = _balance <= 0;
    if (hasService) {
      // A service sale always gets an order record so it can be tracked
      // and thanked; unpaid ones stay Pending and get a to-do.
      orderId = await store.add('orders', {
        'service': _cart
            .where((e) => e['kind'] == 'service' || e['kind'] == 'printing')
            .map((e) => e['name'])
            .join(', '),
        'customer': customer,
        'phone': phone,
        'total': _total,
        'advance': _advance,
        'balance': _balance,
        'status': paid ? 'Completed' : 'Pending',
        'payment': _payment,
        'date': date,
        'ts': now,
      });
      if (!paid) {
        final order = store.col('orders').firstWhere((o) => o['id'] == orderId);
        await store.addTodoForOrder(order);
      }
    }

    // Permanent customer: ticked by default; untick for a one-time
    // walk-in. Merged BY PHONE NUMBER — an existing phone updates the
    // customer (balance + total spent accumulate) instead of duplicating.
    if (_saveCustomer && customer.isNotEmpty) {
      await store.saveCustomer(
        name: customer,
        phone: phone,
        address: _address.text.trim(),
        balanceDelta: _balance,
        spentDelta: _total,
        payment: _payment,
      );
    }

    final savedOrderId = orderId;
    final savedTotal = _total;
    setState(() {
      _cart.clear();
      _advance = 0;
      _discount = 0;
    });
    if (!mounted) return;
    Ui.snack(
      context,
      paid
          ? 'Sale saved — Paid.'
          : 'Sale saved — balance ${rs(_balance)} (Khata).',
    );
    if (paid && savedOrderId != null) {
      await showThankYou(
        context,
        store,
        orderId: savedOrderId,
        customerName: customer.isEmpty ? 'Customer' : customer,
        orderNo: savedOrderId,
        total: savedTotal,
        phone: phone,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.toLowerCase();
    final matches = store.col('stock').where((p) {
      if (q.isEmpty) return true;
      return (p['name'] as String? ?? '').toLowerCase().contains(q) ||
          (p['code'] as String? ?? '').toLowerCase().contains(q);
    }).toList();
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: Ui.dec(
                      'Search product / code',
                      hint: 'Type name or AES-1001…',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _scanToCart,
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: 'Scan QR / barcode',
                ),
              ],
            ),
          ),
          if (q.isNotEmpty)
            ...matches
                .take(5)
                .map(
                  (p) => ListTile(
                    leading: const Icon(Icons.inventory_2),
                    title: Text(p['name'] as String? ?? ''),
                    subtitle: Text(
                      '${rs((p['sell'] as num?)?.toDouble() ?? 0)} · Qty ${(p['qty'] as num?) ?? 0}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.add_circle,
                        color: ShopTheme.green,
                      ),
                      onPressed: () => _addRow({
                        'kind': 'product',
                        'name': p['name'],
                        'price': (p['sell'] as num?)?.toDouble() ?? 0.0,
                        'buy': (p['buy'] as num?)?.toDouble() ?? 0.0,
                        'qty': 1,
                        'productId': p['id'],
                      }),
                    ),
                  ),
                ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('New Sale (Invoice)'),
                  onPressed: () => pushStorePage(
                    context,
                    widget.store,
                    InvoicePage(store: widget.store),
                  ),
                ),
                ActionChip(
                  label: const Text('Service'),
                  onPressed: _pickService,
                ),
                ActionChip(
                  label: const Text('Printing'),
                  onPressed: _pickPrinting,
                ),
                ActionChip(
                  label: const Text('Recharge'),
                  onPressed: _pickRecharge,
                ),
                ActionChip(
                  label: const Text('Online Txn'),
                  onPressed: _pickOnline,
                ),
              ],
            ),
          ),
          const Divider(),
          if (_cart.isEmpty)
            Ui.empty('Cart is empty — search, scan or add a service.')
          else
            ..._cart.asMap().entries.map((e) {
              final item = e.value;
              final qty = (item['qty'] as num?)?.toInt() ?? 1;
              final price = (item['price'] as num?)?.toDouble() ?? 0;
              return ListTile(
                title: Text(item['name'] as String),
                subtitle: Text(
                  '${item['kind']} · ${rs(price)} × $qty'
                  '${item['kind'] == 'online' || item['kind'] == 'recharge' ? '  (turnover ${rs(price * qty)}, profit = commission ${rs(commissionFor(price * qty, (item['ratePer1000'] as num?)?.toDouble() ?? 10))})' : ''}'
                  '${(item['note'] as String?)?.isNotEmpty == true ? '\n${item['note']}' : ''}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      rs(price * qty),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => setState(() {
                        if (qty > 1) {
                          item['qty'] = qty - 1;
                        } else {
                          _cart.removeAt(e.key);
                        }
                      }),
                    ),
                  ],
                ),
              );
            }),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _customer,
                  decoration: Ui.dec(
                    'Customer name',
                    hint: 'Type 2+ letters — saved customers appear below',
                  ),
                  onChanged: (_) => setState(() => _customerInfo = null),
                ),
                // Autocomplete: name (from 2 letters) or phone. Tapping a
                // suggestion auto-fills phone, address, last payment
                // method, and shows balance due / total spent / last visit.
                if (_customer.text.trim().length >= 2)
                  ...store
                      .findCustomers(_customer.text)
                      .take(5)
                      .map(
                        (c) => Card(
                          margin: const EdgeInsets.only(top: 4),
                          child: ListTile(
                            leading: const Icon(Icons.person),
                            title: Text(c['name'] as String? ?? ''),
                            subtitle: Text(
                              '${c['phone'] as String? ?? ''} · Due ${rs((c['balance'] as num?)?.toDouble() ?? 0)}',
                            ),
                            onTap: () => setState(() {
                              _customer.text = c['name'] as String? ?? '';
                              _phone.text = c['phone'] as String? ?? '';
                              _address.text = c['address'] as String? ?? '';
                              final lastPay = c['lastPayment'] as String? ?? '';
                              if (lastPay.isNotEmpty) _payment = lastPay;
                              _customerInfo =
                                  'Balance due ${rs((c['balance'] as num?)?.toDouble() ?? 0)}'
                                  ' · Total spent ${rs((c['totalSpent'] as num?)?.toDouble() ?? 0)}'
                                  ' · Last visit ${c['lastVisit'] as String? ?? '—'}';
                            }),
                          ),
                        ),
                      ),
                if (_customerInfo != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _customerInfo!,
                      style: const TextStyle(
                        color: ShopTheme.muted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: Ui.dec('Customer phone (03xx…)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _address,
                  decoration: Ui.dec('Customer address'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Save this customer permanently'),
                  subtitle: const Text(
                    'Untick for a one-time walk-in customer.',
                  ),
                  value: _saveCustomer,
                  onChanged: (v) => setState(() => _saveCustomer = v ?? true),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _payment,
                  decoration: Ui.dec('Payment method'),
                  items: const [
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    DropdownMenuItem(
                      value: 'Easypaisa',
                      child: Text('Easypaisa'),
                    ),
                    DropdownMenuItem(
                      value: 'JazzCash',
                      child: Text('JazzCash'),
                    ),
                    DropdownMenuItem(value: 'UBL', child: Text('UBL')),
                    DropdownMenuItem(
                      value: 'Bank of Khyber',
                      child: Text('Bank of Khyber'),
                    ),
                    DropdownMenuItem(value: 'Bank', child: Text('Bank')),
                    DropdownMenuItem(value: 'Udhar', child: Text('Udhar')),
                  ],
                  onChanged: (v) => setState(() => _payment = v ?? 'Cash'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: Ui.dec('Discount Rs'),
                        onChanged: (v) =>
                            setState(() => _discount = double.tryParse(v) ?? 0),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: Ui.dec('Advance paid Rs'),
                        onChanged: (v) =>
                            setState(() => _advance = double.tryParse(v) ?? 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Balance due'),
                    Text(
                      rs(_balance),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: _balance > 0
                            ? ShopTheme.orange
                            : ShopTheme.green,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _saveSale,
                    icon: const Icon(Icons.check),
                    label: const Text('Save Sale'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
