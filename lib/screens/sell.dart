import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/thank_you.dart';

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
  final _search = TextEditingController();
  String _payment = 'Cash';
  double _advance = 0;
  double _discount = 0;

  ShopStore get store => widget.store;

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
          for (final s in store.services)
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

  Future<void> _pickPrinting() async {
    final type = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Printing type'),
        children: [
          for (final t in kPrintTypes)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, t),
              child: Text(
                '$t — ${rs((store.printRates[t] as num?)?.toDouble() ?? 0)}',
              ),
            ),
        ],
      ),
    );
    if (type == null) return;
    final rate = (store.printRates[type] as num?)?.toDouble() ?? 0;
    final qty = await Ui.moneyPrompt(
      context,
      title: 'Quantity — $type',
      initial: 1,
    );
    if (qty == null) return;
    _addRow({
      'kind': 'printing',
      'name': type,
      'price': rate,
      'qty': qty.toInt(),
    });
    if (rate == 0) {
      Ui.snack(context, 'Rate for $type is Rs 0 — set it in Printing.');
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
          for (final p in ['Easypaisa', 'JazzCash', 'Bank'])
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
    if (_cart.isEmpty) {
      Ui.snack(context, 'Cart is empty.');
      return;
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
      await store.createSale({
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
      });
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

    if (customer.isNotEmpty) {
      final existing = store
          .col('customers')
          .where((c) => (c['phone'] as String?) == phone && phone.isNotEmpty);
      if (existing.isEmpty) {
        await store.add('customers', {
          'name': customer,
          'phone': phone,
          'balance': _balance,
          'date': date,
        });
      } else if (_balance > 0) {
        final c = existing.first;
        await store.update('customers', c['id'] as String, {
          'balance': ((c['balance'] as num?)?.toDouble() ?? 0) + _balance,
        });
      }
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
                  '${item['kind'] == 'online' || item['kind'] == 'recharge' ? '  (turnover ${rs(price * qty)}, profit = commission ${rs(commissionFor(price * qty, (item['ratePer1000'] as num?)?.toDouble() ?? 10))})' : ''}',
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
              children: [
                TextField(
                  controller: _customer,
                  decoration: Ui.dec('Customer name'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: Ui.dec('Customer phone (03xx…)'),
                ),
                const SizedBox(height: 8),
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
                    DropdownMenuItem(value: 'Bank', child: Text('Bank')),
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
                    onPressed: _saveSale,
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
