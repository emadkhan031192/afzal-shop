import 'package:flutter/material.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/store_scope.dart';
import 'sell.dart';

/// Price Check (v1.1.0+10): scan a product's QR/barcode — or type its
/// code/name — and see ONLY its name + selling price, big and clear.
///
/// * NO buy price, NO stock qty, NO totals, NO money, NO edit/delete,
///   NO navigation to any other screen.
/// * A code that is not found shows "Not found — check the code" and
///   nothing else.
/// * Reads the local store only, so it works offline; an empty store
///   simply finds nothing. No extra permission beyond the camera the
///   scanner already uses. Back returns to Home.
class PriceCheckPage extends StatefulWidget {
  const PriceCheckPage({super.key, this.store});

  /// Explicit store — pushed above the shell's StoreScope, so the store
  /// must travel with the page. Null falls back to the nearest scope (or
  /// the last installed store).
  final ShopStore? store;

  @override
  State<PriceCheckPage> createState() => _PriceCheckPageState();
}

class _PriceCheckPageState extends State<PriceCheckPage> {
  final _code = TextEditingController();
  Map<String, dynamic>? _found;
  bool _searched = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _lookup(ShopStore store, String query) {
    setState(() {
      _found = store.findProductForPriceCheck(query);
      _searched = true;
    });
  }

  Future<void> _scan(ShopStore store) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ScanPage(
          onCode: (code) {
            _code.text = code;
            _lookup(store, code);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store ?? storeOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Price Check')),
      body: ListenableBuilder(
        listenable: store,
        builder: (_, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Scan a product to see its selling price.',
              style: TextStyle(color: ShopTheme.muted),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _scan(store),
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scan QR / Barcode'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              decoration: Ui.dec(
                'Or type a code or name',
                hint: 'AES-1001 or product name',
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (v) => _lookup(store, v),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => _lookup(store, _code.text),
                child: const Text('Check price'),
              ),
            ),
            const SizedBox(height: 24),
            if (_searched && _found != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Text(
                        (_found!['name'] as String?) ?? '',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        rs((_found!['sell'] as num?)?.toDouble() ?? 0),
                        style: const TextStyle(
                          fontSize: 40,
                          fontWeight: FontWeight.bold,
                          color: ShopTheme.green,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            else if (_searched)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Not found — check the code',
                    style: TextStyle(fontSize: 18),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
