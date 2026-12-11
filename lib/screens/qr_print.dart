import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../qr_printing.dart';

/// COMPLETE QR PRINTING SYSTEM.
///
/// * Per product: print one product's label with copies 1 / 2 / 5 / 10.
/// * Whole category: pick a category and print all its labels in one go.
/// * Print ALL: one button for every product in stock.
/// * A4 layouts: Small 40/page (5×8), Medium 24/page (3×8, default),
///   Large 12/page (3×4). Live preview of the A4 pages with page count
///   (e.g. "42 products = 2 pages at 24/page") before printing.
/// * Each label: QR (AES-#### code), name, code, sell price Rs, shop name.
/// * Output: a real multi-page A4 PDF (`pdf` + `printing`) with Share PDF
///   and Print buttons, plus an optional cut-guides/borders toggle.
class QrPrintPage extends StatefulWidget {
  const QrPrintPage({super.key, required this.store});
  final ShopStore store;

  @override
  State<QrPrintPage> createState() => _QrPrintPageState();
}

class _QrPrintPageState extends State<QrPrintPage> {
  String _q = '';
  String _cat = 'All';
  QrLabelLayout _layout = QrLabelLayout.medium;
  bool _cutGuides = true;
  final Set<String> _selected = {};
  final Map<String, int> _copies = {};
  bool _busy = false;

  ShopStore get store => widget.store;

  List<Map<String, dynamic>> get _filtered {
    return store.col('stock').where((p) {
      if (_cat != 'All' && (p['category'] as String?) != _cat) return false;
      if (_q.isEmpty) return true;
      final q = _q.toLowerCase();
      return (p['name'] as String? ?? '').toLowerCase().contains(q) ||
          (p['code'] as String? ?? '').toLowerCase().contains(q);
    }).toList();
  }

  List<String> get _categories {
    final cats = <String>{
      ...kStockCategories,
      for (final p in store.col('stock'))
        if ((p['category'] as String?)?.isNotEmpty == true)
          p['category'] as String,
    };
    return cats.toList()..sort();
  }

  List<QrLabelItem> get _selectedItems {
    return store
        .col('stock')
        .where((p) => _selected.contains(p['id']))
        .map(
          (p) => QrLabelItem(
            name: p['name'] as String? ?? '',
            code: p['code'] as String? ?? '',
            sellPrice: (p['sell'] as num?)?.toDouble() ?? 0,
            copies: _copies[p['id'] as String] ?? 1,
          ),
        )
        .toList();
  }

  int get _totalLabels => totalLabelCopies(_selectedItems);
  int get _pages => qrPagesNeeded(_selectedItems, _layout);

  String get _summary {
    if (_selected.isEmpty) return 'Nothing selected — pick products below.';
    return '${_selected.length} product${_selected.length == 1 ? '' : 's'} · '
        '$_totalLabels label${_totalLabels == 1 ? '' : 's'} = '
        '$_pages page${_pages == 1 ? '' : 's'} at '
        '${_layout.labelsPerPage}/page';
  }

  void _selectAll() => setState(
    () => _selected.addAll(store.col('stock').map((p) => p['id'] as String)),
  );

  void _selectCategory() {
    if (_cat == 'All') {
      _selectAll();
      return;
    }
    setState(
      () => _selected.addAll(
        store
            .col('stock')
            .where((p) => p['category'] == _cat)
            .map((p) => p['id'] as String),
      ),
    );
  }

  Future<void> _print({List<QrLabelItem>? only}) async {
    final items = only ?? _selectedItems;
    if (items.isEmpty) {
      Ui.snack(context, 'Select at least one product first — no blank PDF.');
      return;
    }
    setState(() => _busy = true);
    try {
      final pdf = await buildQrLabelsPdf(
        items: items,
        layout: _layout,
        cutGuides: _cutGuides,
        shopName: (store.profile['name'] as String?) ?? 'Afzal E Services',
      );
      if (pdf == null) {
        Ui.snack(context, 'Nothing to print.');
        return;
      }
      await Printing.layoutPdf(onLayout: (_) async => pdf);
    } catch (e) {
      if (mounted) Ui.snack(context, 'Print failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sharePdf() async {
    final items = _selectedItems;
    if (items.isEmpty) {
      Ui.snack(context, 'Select at least one product first — no blank PDF.');
      return;
    }
    setState(() => _busy = true);
    try {
      final pdf = await buildQrLabelsPdf(
        items: items,
        layout: _layout,
        cutGuides: _cutGuides,
        shopName: (store.profile['name'] as String?) ?? 'Afzal E Services',
      );
      if (pdf == null) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              pdf,
              name: 'qr-labels-a4.pdf',
              mimeType: 'application/pdf',
            ),
          ],
          text: 'QR labels — Afzal E Services ($_pages page(s), A4)',
        ),
      );
    } catch (e) {
      if (mounted) Ui.snack(context, 'Share failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = _filtered;
    final previewLabels = expandLabelCopies(_selectedItems)
        .take(_layout.labelsPerPage)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Print QR Labels — A4')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // --- layout picker ---
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'A4 layout',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 8,
              children: [
                for (final l in QrLabelLayout.values)
                  ChoiceChip(
                    label: Text(l.label),
                    selected: _layout == l,
                    onSelected: (_) => setState(() => _layout = l),
                  ),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('Cut guides / borders'),
            subtitle: const Text('Draw a border around each label for cutting'),
            value: _cutGuides,
            onChanged: (v) => setState(() => _cutGuides = v),
          ),
          // --- live summary + preview ---
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ShopTheme.navy.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _summary,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          if (previewLabels.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Preview — page 1 of $_pages (A4)',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  AspectRatio(
                    aspectRatio: 210 / 297, // A4 portrait
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.grey),
                      ),
                      padding: const EdgeInsets.all(6),
                      child: GridView.builder(
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _layout.columns,
                          childAspectRatio: _layout == QrLabelLayout.large
                              ? 1.1
                              : 1.25,
                        ),
                        itemCount: previewLabels.length,
                        itemBuilder: (ctx, i) {
                          final item = previewLabels[i];
                          return Container(
                            decoration: BoxDecoration(
                              border: _cutGuides
                                  ? Border.all(color: Colors.grey.shade400)
                                  : null,
                            ),
                            padding: const EdgeInsets.all(2),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                QrImageView(
                                  data: item.code,
                                  size: _layout == QrLabelLayout.large
                                      ? 52
                                      : 30,
                                ),
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: _layout == QrLabelLayout.large
                                        ? 10
                                        : 7,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                Text(
                                  '${item.code} · ${rs(item.sellPrice)}',
                                  style: const TextStyle(fontSize: 6),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Ui.empty(
              'No labels yet — select products below. Empty selection never produces a blank PDF.',
            ),
          // --- actions ---
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || _selected.isEmpty
                        ? null
                        : () => _print(),
                    icon: const Icon(Icons.print),
                    label: const Text('Print'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy || _selected.isEmpty ? null : _sharePdf,
                    icon: const Icon(Icons.share),
                    label: const Text('Share PDF'),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: OutlinedButton.icon(
              onPressed: _busy || store.col('stock').isEmpty
                  ? null
                  : () {
                      _selectAll();
                      _print();
                    },
              icon: const Icon(Icons.print),
              label: const Text('Print ALL products'),
            ),
          ),
          const Divider(),
          // --- selection UI ---
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              onChanged: (v) => setState(() => _q = v),
              decoration: Ui.dec('Search products…', hint: 'Name or AES-1001'),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: DropdownButtonFormField<String>(
              initialValue: _cat,
              decoration: Ui.dec('Category'),
              items: [
                const DropdownMenuItem(
                  value: 'All',
                  child: Text('All categories'),
                ),
                for (final c in _categories)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _cat = v ?? 'All'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('Select All'),
                  onPressed: _selectAll,
                ),
                ActionChip(
                  label: Text(
                    _cat == 'All' ? 'Select Category' : 'Select $_cat',
                  ),
                  onPressed: _selectCategory,
                ),
                ActionChip(
                  label: const Text('Clear'),
                  onPressed: () => setState(() => _selected.clear()),
                ),
              ],
            ),
          ),
          if (products.isEmpty)
            Ui.empty('No products match.')
          else
            ...products.map((p) {
              final id = p['id'] as String;
              final checked = _selected.contains(id);
              final copies = _copies[id] ?? 1;
              return CheckboxListTile(
                value: checked,
                title: Text(p['name'] as String? ?? ''),
                subtitle: Text(
                  '${p['code'] ?? ''} · ${rs((p['sell'] as num?)?.toDouble() ?? 0)} · Qty ${(p['qty'] as num?) ?? 0}',
                ),
                secondary: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Per-product copies: 1 / 2 / 5 / 10
                    DropdownButton<int>(
                      value: copies,
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('×1')),
                        DropdownMenuItem(value: 2, child: Text('×2')),
                        DropdownMenuItem(value: 5, child: Text('×5')),
                        DropdownMenuItem(value: 10, child: Text('×10')),
                      ],
                      onChanged: (v) => setState(() => _copies[id] = v ?? 1),
                    ),
                    IconButton(
                      tooltip: 'Print this product only',
                      icon: const Icon(Icons.print, size: 20),
                      onPressed: () => _print(
                        only: [
                          QrLabelItem(
                            name: p['name'] as String? ?? '',
                            code: p['code'] as String? ?? '',
                            sellPrice: (p['sell'] as num?)?.toDouble() ?? 0,
                            copies: copies,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _selected.add(id);
                  } else {
                    _selected.remove(id);
                  }
                }),
              );
            }),
        ],
      ),
    );
  }
}
