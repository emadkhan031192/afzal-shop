import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../qr_printing.dart';
import '../widgets/store_scope.dart';
import 'qr_print.dart';
import 'sell.dart';

/// Stock / Inventory: list, search, category filter, add/edit, low-stock
/// and dead-stock badges, Stock-In, Stock Count, and QR label printing.
class StockScreen extends StatefulWidget {
  const StockScreen({super.key, required this.store});
  final ShopStore store;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  String _q = '';
  String _cat = 'All';
  bool _showDead = false;
  // Fix 10a — true after pressing Enter with an exact-code match:
  // the list shows only that code until the query changes.
  bool _exactCode = false;

  ShopStore get store => widget.store;

  Future<void> _editProduct([Map<String, dynamic>? p]) async {
    final name = TextEditingController(text: p?['name'] as String? ?? '');
    final brand = TextEditingController(text: p?['brand'] as String? ?? '');
    final buy = TextEditingController(
      text: p == null ? '' : ((p['buy'] as num?)?.toString() ?? ''),
    );
    final sell = TextEditingController(
      text: p == null ? '' : ((p['sell'] as num?)?.toString() ?? ''),
    );
    final qty = TextEditingController(
      text: p == null ? '' : ((p['qty'] as num?)?.toString() ?? ''),
    );
    final imei = TextEditingController(text: p?['imei'] as String? ?? '');
    var cat = (p?['category'] as String?) ?? kStockCategories.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(p == null ? 'Add product' : 'Edit product'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: Ui.dec('Name')),
                const SizedBox(height: 8),
                TextField(controller: brand, decoration: Ui.dec('Brand')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: cat,
                  decoration: Ui.dec('Category'),
                  items: [
                    for (final c in kStockCategories)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (v) => setD(() => cat = v ?? cat),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: buy,
                  keyboardType: TextInputType.number,
                  decoration: Ui.dec('Buy price Rs'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: sell,
                  keyboardType: TextInputType.number,
                  decoration: Ui.dec('Sell price Rs'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: qty,
                  keyboardType: TextInputType.number,
                  decoration: Ui.dec('Quantity'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: imei,
                  decoration: Ui.dec('IMEI / Serial (optional)'),
                ),
                if (p != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Code: ${p['code']}',
                      style: const TextStyle(color: ShopTheme.muted),
                    ),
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
    if (ok != true || name.text.trim().isEmpty) return;
    final data = {
      'name': name.text.trim(),
      'brand': brand.text.trim(),
      'category': cat,
      'buy': double.tryParse(buy.text) ?? 0.0,
      'sell': double.tryParse(sell.text) ?? 0.0,
      'qty': int.tryParse(qty.text) ?? 0,
      'imei': imei.text.trim(),
    };
    if (p == null) {
      final code = qrCodeFor(
        nextQrNumber(
          store.col('stock').map((e) => (e['code'] as String?) ?? ''),
        ),
      );
      await store.add('stock', {
        ...data,
        'code': code,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'lastSoldAt': DateTime.now().millisecondsSinceEpoch,
      });
    } else {
      await store.update('stock', p['id'] as String, data);
    }
  }

  Future<void> _stockIn() async {
    String? code;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ScanPage(onCode: (c) => code = c)),
    );
    Map<String, dynamic>? product;
    if (code != null) {
      final m = store
          .col('stock')
          .where(
            (p) => (p['code'] as String?)?.toUpperCase() == code!.toUpperCase(),
          );
      if (m.isNotEmpty) product = m.first;
    }
    product ??= await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Stock-In — pick product'),
        children: [
          for (final p in store.col('stock'))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text(p['name'] as String),
            ),
        ],
      ),
    );
    if (product == null) return;
    final qty = await Ui.moneyPrompt(
      context,
      title: 'Stock-In qty — ${product['name']}',
    );
    if (qty == null) return;
    final vendor = await Ui.textPrompt(
      context,
      title: 'Vendor (optional)',
      label: 'Vendor name',
    );
    await store.adjustStock(product['id'] as String, qty.toInt());
    if (vendor != null && vendor.isNotEmpty) {
      await store.add('vendors', {'name': vendor, 'date': Ui.todayKey()});
    }
    if (mounted) Ui.snack(context, 'Stock-In saved.');
  }

  void _openCount() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => StockCountPage(store: store)),
    );
  }

  void _openLabels() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => QrPrintPage(store: store)),
    );
  }

  /// Assign the next AES-#### code to a product that has none.
  Future<void> _generateCode(Map<String, dynamic> p) async {
    final code = qrCodeFor(
      nextQrNumber(store.col('stock').map((e) => (e['code'] as String?) ?? '')),
    );
    await store.update('stock', p['id'] as String, {'code': code});
    if (mounted) Ui.snack(context, 'QR code $code assigned to ${p['name']}.');
  }

  /// Enlarge a product's QR and print just that label.
  Future<void> _showQrDialog(Map<String, dynamic> p) async {
    final code = (p['code'] as String?) ?? '';
    final name = (p['name'] as String?) ?? '';
    final sell = (p['sell'] as num?)?.toDouble() ?? 0;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(data: code, size: 220),
            const SizedBox(height: 8),
            Text(
              '$code · ${rs(sell)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              final pdf = await buildQrLabelsPdf(
                items: [QrLabelItem(name: name, code: code, sellPrice: sell)],
                layout: QrLabelLayout.large,
                shopName:
                    (store.profile['name'] as String?) ?? 'Afzal E Services',
              );
              if (pdf == null) return;
              await Printing.layoutPdf(onLayout: (_) async => pdf);
            },
            icon: const Icon(Icons.print),
            label: const Text('Print this label'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Fix 10a — Stock code search: name / brand / code. Pressing Enter
    // narrows the list to the exact code (a scanned code jumps straight
    // to its product); any other text keeps filtering as you type.
    var list = store.col('stock').where((p) {
      if (_cat != 'All' && p['category'] != _cat) return false;
      if (_q.isEmpty) return true;
      if (_exactCode) {
        return (p['code'] as String? ?? '').toLowerCase() == _q.toLowerCase();
      }
      final q = _q.toLowerCase();
      return (p['name'] as String? ?? '').toLowerCase().contains(q) ||
          (p['brand'] as String? ?? '').toLowerCase().contains(q) ||
          (p['code'] as String? ?? '').toLowerCase().contains(q);
    }).toList();
    if (_showDead) list = store.deadStock();
    final low = store.lowStock();
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              onChanged: (v) => setState(() {
                _q = v;
                _exactCode = false;
              }),
              onSubmitted: (v) => setState(() {
                _q = v;
                _exactCode = store
                    .col('stock')
                    .any(
                      (p) =>
                          (p['code'] as String? ?? '').toLowerCase() ==
                          v.toLowerCase(),
                    );
              }),
              textInputAction: TextInputAction.search,
              decoration: Ui.dec(
                'Search stock…',
                hint: 'Name, brand or AES-1001 (Enter = exact code)',
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final c in ['All', ...kStockCategories])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(c),
                      selected: _cat == c && !_showDead,
                      onSelected: (_) => setState(() {
                        _cat = c;
                        _showDead = false;
                      }),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('Dead Stock (${store.deadStock().length})'),
                    selected: _showDead,
                    onSelected: (_) => setState(() => _showDead = !_showDead),
                  ),
                ),
              ],
            ),
          ),
          if (low.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ShopTheme.orange.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Low stock (${low.length}): ${low.map((p) => p['name']).join(', ')}',
                  style: const TextStyle(color: ShopTheme.orange),
                ),
              ),
            ),
          Expanded(
            child: list.isEmpty
                ? Ui.empty('No stock yet. Tap + to add your first product.')
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (ctx, i) {
                      final p = list[i];
                      final qty = (p['qty'] as num?)?.toInt() ?? 0;
                      final dead = store.deadStock().contains(p);
                      final code = (p['code'] as String?) ?? '';
                      return ListTile(
                        leading: code.isEmpty
                            ? IconButton(
                                tooltip: 'Generate QR code',
                                icon: const Icon(
                                  Icons.qr_code,
                                  color: ShopTheme.orange,
                                ),
                                onPressed: () => _generateCode(p),
                              )
                            : InkWell(
                                onTap: () => _showQrDialog(p),
                                borderRadius: BorderRadius.circular(8),
                                child: QrImageView(data: code, size: 44),
                              ),
                        title: Text(p['name'] as String? ?? ''),
                        subtitle: Text(
                          '${code.isEmpty ? 'No QR code — tap the icon to generate one' : code} · ${p['category'] ?? ''} · '
                          'Qty $qty · '
                          'Buy ${rs((p['buy'] as num?)?.toDouble() ?? 0)} · '
                          'Sell ${rs((p['sell'] as num?)?.toDouble() ?? 0)}'
                          '${(p['imei'] as String?)?.isNotEmpty == true ? ' · IMEI ${p['imei']}' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isLowStock(qty))
                              const Chip(
                                label: Text('LOW'),
                                backgroundColor: ShopTheme.orange,
                                labelStyle: TextStyle(color: Colors.white),
                              ),
                            if (dead) const Chip(label: Text('DEAD')),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.red,
                              ),
                              tooltip: 'Delete',
                              onPressed: () => confirmDeleteRecord(
                                context,
                                store,
                                'stock',
                                p['id'] as String,
                              ),
                            ),
                          ],
                        ),
                        onTap: () => _editProduct(p),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.small(
            heroTag: 'in',
            onPressed: _stockIn,
            tooltip: 'Stock-In (scan)',
            child: const Icon(Icons.input),
          ),
          const SizedBox(height: 8),
          FloatingActionButton.small(
            heroTag: 'count',
            onPressed: _openCount,
            tooltip: 'Stock Count',
            child: const Icon(Icons.fact_check),
          ),
          const SizedBox(height: 8),
          FloatingActionButton.small(
            heroTag: 'qr',
            onPressed: _openLabels,
            tooltip: 'Print QR Labels',
            child: const Icon(Icons.qr_code),
          ),
          const SizedBox(height: 8),
          FloatingActionButton(
            heroTag: 'add',
            onPressed: () => _editProduct(),
            tooltip: 'Add product',
            child: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}

/// Stock Count mode: scan shelf QRs, see scanned X/Y, Finish shows the
/// missing list.
class StockCountPage extends StatefulWidget {
  const StockCountPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<StockCountPage> createState() => _StockCountPageState();
}

class _StockCountPageState extends State<StockCountPage> {
  final Set<String> _scanned = {};

  void _scan() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          onCode: (code) {
            final m = widget.store
                .col('stock')
                .where(
                  (p) =>
                      (p['code'] as String?)?.toUpperCase() ==
                      code.toUpperCase(),
                );
            if (m.isNotEmpty) {
              setState(() => _scanned.add(m.first['id'] as String));
            } else {
              Ui.snack(context, 'Code $code is not in stock.');
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.store.col('stock');
    final missing = all.where((p) => !_scanned.contains(p['id'])).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Stock Count')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Scanned ${_scanned.length} / ${all.length}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
          ),
          LinearProgressIndicator(
            value: all.isEmpty ? 0 : _scanned.length / all.length,
          ),
          Expanded(
            child: ListView.builder(
              itemCount: all.length,
              itemBuilder: (ctx, i) {
                final p = all[i];
                final done = _scanned.contains(p['id']);
                return CheckboxListTile(
                  value: done,
                  title: Text(p['name'] as String? ?? ''),
                  subtitle: Text(p['code'] as String? ?? ''),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _scanned.add(p['id'] as String);
                    } else {
                      _scanned.remove(p['id']);
                    }
                  }),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text('Missing (${missing.length})'),
                          content: SingleChildScrollView(
                            child: Text(
                              missing.isEmpty
                                  ? 'Nothing missing — full count!'
                                  : missing
                                        .map(
                                          (p) => '${p['name']} (${p['code']})',
                                        )
                                        .join('\n'),
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('OK'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('Finish — missing list'),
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
