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
/// * Per product: print one product's label with copies 1 / 2 / 5 / 10 / 20
///   (quick chips) plus a custom number box and +/- per item.
/// * Whole category: pick a category and print all its labels in one go.
/// * Print ALL: one button for every product in stock.
/// * Manual labels: Code / Name / Sell Price / Copies — Add to Print Queue.
///   For products not in stock, services, price changes, damaged-label
///   reprints. Manual labels mix with stock labels on the same A4 pages.
/// * Custom QR: type any text / link / WhatsApp number / Google Maps link
///   and generate a customer-facing QR; one ready-made Shop QR opens
///   WhatsApp to 03161185662 (wa.me/923161185662).
/// * Per label: QR Code, Barcode (Code128), or Both (QR + barcode).
/// * Label toggles: Show Price / Show Code / Show Shop Name / Cut Border.
/// * A4 layouts: Small 40/page (5×8), Medium 24/page (3×8, default),
///   Large 12/page (3×4). Live preview of the A4 pages with page count
///   (e.g. "42 products = 2 pages at 24/page") before printing.
/// * Each label: QR (AES-#### code), name, code, sell price Rs, shop name.
/// * Output: a real multi-page A4 PDF (`pdf` + `printing`) with Share PDF
///   and Print buttons.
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
  bool _showPrice = true;
  bool _showCode = true;
  bool _showShopName = true;
  final Set<String> _selected = {};
  final Map<String, int> _copies = {};
  final Map<String, LabelCodeKind> _kinds = {};
  final List<QrLabelItem> _manual = [];
  bool _busy = false;

  // Manual label form.
  final _mCode = TextEditingController();
  final _mName = TextEditingController();
  final _mPrice = TextEditingController();
  final _mCopies = TextEditingController(text: '1');

  // Custom QR form.
  final _customText = TextEditingController();

  ShopStore get store => widget.store;

  QrLabelOptions get _options => QrLabelOptions(
    showPrice: _showPrice,
    showCode: _showCode,
    showShopName: _showShopName,
    cutGuides: _cutGuides,
  );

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
            codeKind: _kinds[p['id'] as String] ?? LabelCodeKind.qr,
          ),
        )
        .toList();
  }

  /// Stock labels + manual labels, mixed on the same A4 pages.
  List<QrLabelItem> get _allItems => [..._selectedItems, ..._manual];

  int get _totalLabels => totalLabelCopies(_allItems);
  int get _pages => qrPagesNeeded(_allItems, _layout);

  String get _summary {
    if (_allItems.isEmpty) {
      return 'Nothing selected — pick products below or add a manual label.';
    }
    final stockN = _selected.length;
    final manualN = _manual.length;
    final parts = <String>[];
    if (stockN > 0) parts.add('$stockN product${stockN == 1 ? '' : 's'}');
    if (manualN > 0) {
      parts.add('$manualN manual label${manualN == 1 ? '' : 's'}');
    }
    return '${parts.join(' + ')} · '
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

  /// Quick copies: set the same copies for every selected stock product.
  void _setCopiesForSelected(int n) {
    setState(() {
      for (final id in _selected) {
        _copies[id] = n;
      }
    });
  }

  void _addManualLabel() {
    final code = _mCode.text.trim();
    final name = _mName.text.trim();
    final price = double.tryParse(_mPrice.text.trim()) ?? 0;
    final copies = int.tryParse(_mCopies.text.trim()) ?? 1;
    if (name.isEmpty) {
      Ui.snack(context, 'Type a name for the manual label first.');
      return;
    }
    if (code.isEmpty) {
      Ui.snack(context, 'Type a code (e.g. AES-1001) for the manual label.');
      return;
    }
    setState(() {
      _manual.add(
        QrLabelItem(
          name: name,
          code: code,
          sellPrice: price,
          copies: copies.clamp(1, 999),
        ),
      );
      _mCode.clear();
      _mName.clear();
      _mPrice.clear();
      _mCopies.text = '1';
    });
    Ui.snack(context, 'Manual label added to the print queue.');
  }

  void _addCustomQrToQueue() {
    final text = _customText.text.trim();
    if (text.isEmpty) {
      Ui.snack(context, 'Type some text or a link first.');
      return;
    }
    setState(() {
      _manual.add(
        QrLabelItem(
          name: 'Afzal E Services',
          code: 'Custom QR',
          sellPrice: 0,
          copies: 1,
          qrData: text,
        ),
      );
    });
    Ui.snack(context, 'Custom QR added to the print queue.');
  }

  Future<void> _print({List<QrLabelItem>? only}) async {
    final items = only ?? _allItems;
    if (items.isEmpty) {
      Ui.snack(context, 'Select at least one product first — no blank PDF.');
      return;
    }
    setState(() => _busy = true);
    try {
      final pdf = await buildQrLabelsPdf(
        items: items,
        layout: _layout,
        options: _options,
        shopName: (store.profile['name'] as String?) ?? 'Afzal E Services',
      );
      if (pdf == null) {
        if (mounted) Ui.snack(context, 'Nothing to print.');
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
    final items = _allItems;
    if (items.isEmpty) {
      Ui.snack(context, 'Select at least one product first — no blank PDF.');
      return;
    }
    setState(() => _busy = true);
    try {
      final pdf = await buildQrLabelsPdf(
        items: items,
        layout: _layout,
        options: _options,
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
  void dispose() {
    _mCode.dispose();
    _mName.dispose();
    _mPrice.dispose();
    _mCopies.dispose();
    _customText.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final products = _filtered;
    final previewLabels = expandLabelCopies(_allItems)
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
          // --- label toggles (applied to every label in the queue) ---
          SwitchListTile(
            title: const Text('Show price on labels'),
            value: _showPrice,
            onChanged: (v) => setState(() => _showPrice = v),
          ),
          SwitchListTile(
            title: const Text('Show code on labels'),
            value: _showCode,
            onChanged: (v) => setState(() => _showCode = v),
          ),
          SwitchListTile(
            title: const Text('Show shop name on labels'),
            value: _showShopName,
            onChanged: (v) => setState(() => _showShopName = v),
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
                          // Small layout: stacked — name up to 3 lines, no
                          // truncation (v16.1 fix, mirrors the PDF).
                          final nameLines = _layout == QrLabelLayout.small
                              ? 3
                              : 2;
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
                                if (item.codeKind != LabelCodeKind.barcode)
                                  QrImageView(
                                    data: item.qrData,
                                    size: _layout == QrLabelLayout.large
                                        ? 52
                                        : 30,
                                  ),
                                Text(
                                  item.name,
                                  maxLines: nameLines,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: _layout == QrLabelLayout.large
                                        ? 10
                                        : 7,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                if (_showCode || _showPrice)
                                  Text(
                                    [
                                      if (_showCode) item.code,
                                      if (_showPrice && item.sellPrice > 0)
                                        rs(item.sellPrice),
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.visible,
                                    softWrap: false,
                                    style: const TextStyle(fontSize: 6),
                                  ),
                                // Barcode strip at the bottom, full width
                                // (preview bars only — the PDF carries the
                                // real scannable Code128).
                                if (item.codeKind != LabelCodeKind.qr)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: _BarcodePreviewStrip(
                                      code: item.code,
                                    ),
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
              'No labels yet — select products below or add a manual label. '
              'Empty selection never produces a blank PDF.',
            ),
          // --- actions ---
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || _allItems.isEmpty
                        ? null
                        : () => _print(),
                    icon: const Icon(Icons.print),
                    label: const Text('Print'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy || _allItems.isEmpty ? null : _sharePdf,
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
          // --- manual label form ---
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'Manual label — not in stock? Type it here',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'For products not in stock, services, price changes, or '
              'damaged-label reprints. Manual labels print on the same A4 '
              'pages as stock labels.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _mCode,
                        decoration: Ui.dec(
                          'Code',
                          hint: 'e.g. AES-1001 (or type/scan manually)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _mName,
                        decoration: Ui.dec('Name'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _mPrice,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: Ui.dec('Sell Price Rs'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _mCopies,
                        keyboardType: TextInputType.number,
                        decoration: Ui.dec('Copies'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _addManualLabel,
                    icon: const Icon(Icons.add),
                    label: const Text('Add to Print Queue'),
                  ),
                ),
              ],
            ),
          ),
          if (_manual.isNotEmpty)
            ..._manual.asMap().entries.map((e) {
              final i = e.key;
              final item = e.value;
              return ListTile(
                leading: QrImageView(data: item.qrData, size: 36),
                title: Text(item.name),
                subtitle: Text(
                  '${item.code} · ${item.sellPrice > 0 ? rs(item.sellPrice) : 'no price'} · ${item.codeKind.label}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CopiesEditor(
                      value: item.copies,
                      onChanged: (n) => setState(() {
                        _manual[i] = QrLabelItem(
                          name: item.name,
                          code: item.code,
                          sellPrice: item.sellPrice,
                          copies: n,
                          qrData: item.qrData,
                          codeKind: item.codeKind,
                        );
                      }),
                    ),
                    DropdownButton<LabelCodeKind>(
                      value: item.codeKind,
                      items: [
                        for (final k in LabelCodeKind.values)
                          DropdownMenuItem(value: k, child: Text(k.shortLabel)),
                      ],
                      onChanged: (v) => setState(() {
                        if (v == null) return;
                        _manual[i] = QrLabelItem(
                          name: item.name,
                          code: item.code,
                          sellPrice: item.sellPrice,
                          copies: item.copies,
                          qrData: item.qrData,
                          codeKind: v,
                        );
                      }),
                    ),
                    IconButton(
                      tooltip: 'Remove from queue',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _manual.removeAt(i)),
                    ),
                  ],
                ),
              );
            }),
          const Divider(),
          // --- custom QR ---
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'Custom QR — any text, link or number',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Customer-facing QR, not stock: a WhatsApp number, Google '
              'Maps link, payment link, or any text.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _customText,
                  decoration: Ui.dec(
                    'Text / link / WhatsApp number',
                    hint: 'e.g. https://wa.me/923161185662',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (_customText.text.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Center(
                    child: QrImageView(
                      data: _customText.text.trim(),
                      size: 160,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _addCustomQrToQueue,
                          icon: const Icon(Icons.add),
                          label: const Text('Add to print queue'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _print(
                                  only: [
                                    QrLabelItem(
                                      name: 'Afzal E Services',
                                      code: 'Custom QR',
                                      sellPrice: 0,
                                      qrData: _customText.text.trim(),
                                    ),
                                  ],
                                ),
                          icon: const Icon(Icons.print),
                          label: const Text('Print this QR'),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      setState(() => _customText.text = kShopWhatsAppQr);
                      _addCustomQrToQueue();
                    },
                    icon: const Icon(Icons.qr_code),
                    label: const Text('Shop QR — WhatsApp 03161185662'),
                  ),
                ),
                const Text(
                  'The Shop QR opens WhatsApp to the shop number.',
                  style: TextStyle(color: ShopTheme.muted, fontSize: 12),
                ),
              ],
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
          if (_selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Copies for all selected:',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in [1, 2, 5, 10, 20])
                        ActionChip(
                          label: Text('×$n'),
                          onPressed: () => _setCopiesForSelected(n),
                        ),
                    ],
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
              final kind = _kinds[id] ?? LabelCodeKind.qr;
              return CheckboxListTile(
                value: checked,
                title: Text(p['name'] as String? ?? ''),
                subtitle: Text(
                  '${p['code'] ?? ''} · ${rs((p['sell'] as num?)?.toDouble() ?? 0)} · Qty ${(p['qty'] as num?) ?? 0}',
                ),
                secondary: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CopiesEditor(
                      value: copies,
                      onChanged: (n) => setState(() => _copies[id] = n),
                    ),
                    DropdownButton<LabelCodeKind>(
                      value: kind,
                      items: [
                        for (final k in LabelCodeKind.values)
                          DropdownMenuItem(value: k, child: Text(k.shortLabel)),
                      ],
                      onChanged: (v) => setState(() {
                        if (v != null) _kinds[id] = v;
                      }),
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
                            codeKind: kind,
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

/// Preview-only barcode strip: deterministic black/white bars derived
/// from the code, so the on-screen preview shows where the barcode goes.
/// The PDF itself carries the real scannable Code128 (see qr_printing.dart).
class _BarcodePreviewStrip extends StatelessWidget {
  const _BarcodePreviewStrip({required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final bars = <Widget>[];
    var black = true;
    for (final rune in code.runes) {
      final w = (rune % 3) + 1;
      bars.add(
        Container(
          width: w.toDouble(),
          height: 10,
          color: black ? Colors.black : Colors.white,
        ),
      );
      black = !black;
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: bars),
    );
  }
}

/// Copies editor: [-] [number box] [+]. Number box accepts any custom
/// count; +/- step by 1 (min 1, max 999).
class _CopiesEditor extends StatefulWidget {
  const _CopiesEditor({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_CopiesEditor> createState() => _CopiesEditorState();
}

class _CopiesEditorState extends State<_CopiesEditor> {
  late final TextEditingController _c = TextEditingController(
    text: widget.value.toString(),
  );

  @override
  void didUpdateWidget(covariant _CopiesEditor old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && _c.text != widget.value.toString()) {
      _c.text = widget.value.toString();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit(String v) {
    final n = int.tryParse(v);
    if (n != null) {
      widget.onChanged(n.clamp(1, 999));
    } else {
      _c.text = widget.value.toString();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'One fewer copy',
          icon: const Icon(Icons.remove, size: 18),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          onPressed: widget.value > 1
              ? () => widget.onChanged(widget.value - 1)
              : null,
        ),
        SizedBox(
          width: 44,
          child: TextField(
            controller: _c,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.symmetric(vertical: 4),
              isDense: true,
            ),
            onSubmitted: _submit,
          ),
        ),
        IconButton(
          tooltip: 'One more copy',
          icon: const Icon(Icons.add, size: 18),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          onPressed: widget.value < 999
              ? () => widget.onChanged(widget.value + 1)
              : null,
        ),
      ],
    );
  }
}
