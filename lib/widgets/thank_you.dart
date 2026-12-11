import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';

/// Thank You card shown automatically when an order is marked Completed
/// or an invoice is marked Paid.
///
/// 3 templates:
/// 1. Classic Navy/Green — brand colours with logo text.
/// 2. Minimal White — with the Urdu line "Shukriya! Dobara tashreef layein."
/// 3. Premium Gold.
///
/// The card is captured with a RepaintBoundary and shared as a PNG on
/// WhatsApp via share_plus, with a wa.me text fallback.
class ThankYouCard extends StatelessWidget {
  const ThankYouCard({
    super.key,
    required this.template,
    required this.customerName,
    required this.orderNo,
    required this.total,
    required this.date,
    required this.shopName,
    required this.shopPhone,
  });

  final String template;
  final String customerName;
  final String orderNo;
  final double total;
  final String date;
  final String shopName;
  final String shopPhone;

  @override
  Widget build(BuildContext context) {
    switch (template) {
      case 'minimal':
        return _card(
          bg: Colors.white,
          border: ShopTheme.navy,
          children: [
            Text(
              shopName,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: ShopTheme.navy,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'Thank You!',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w300),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            const Text(
              'Shukriya! Dobara tashreef layein.',
              style: TextStyle(fontSize: 15, color: ShopTheme.muted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            _line('Customer', customerName),
            _line('Order', orderNo),
            _line('Total', rs(total)),
            _line('Date', date),
            const SizedBox(height: 10),
            Text(
              shopPhone,
              style: const TextStyle(fontSize: 12, color: ShopTheme.muted),
              textAlign: TextAlign.center,
            ),
          ],
        );
      case 'gold':
        return _card(
          bg: const Color(0xFFFFF8E1),
          border: const Color(0xFFB8860B),
          children: [
            const Text(
              '★ Thank You ★',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: Color(0xFF8B6914),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              shopName,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Color(0xFF8B6914),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            _line('Customer', customerName, dark: true),
            _line('Order', orderNo, dark: true),
            _line('Total', rs(total), dark: true),
            _line('Date', date, dark: true),
            const SizedBox(height: 10),
            Text(
              'We appreciate your business — $shopPhone',
              style: const TextStyle(fontSize: 12, color: Color(0xFF8B6914)),
              textAlign: TextAlign.center,
            ),
          ],
        );
      case 'classic':
      default:
        return _card(
          bg: ShopTheme.navy,
          border: ShopTheme.green,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: ShopTheme.green,
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Text(
                      'A',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    shopName,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Thank You!',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                color: ShopTheme.green,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            const Text(
              'Your order is complete. Shukriya!',
              style: TextStyle(color: Colors.white70),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            _line('Customer', customerName, light: true),
            _line('Order', orderNo, light: true),
            _line('Total', rs(total), light: true),
            _line('Date', date, light: true),
            const SizedBox(height: 10),
            Text(
              shopPhone,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
              textAlign: TextAlign.center,
            ),
          ],
        );
    }
  }

  Widget _card({
    required Color bg,
    required Color border,
    required List<Widget> children,
  }) => Container(
    width: 320,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: border, width: 2),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _line(String k, String v, {bool light = false, bool dark = false}) {
    final labelColor = light
        ? Colors.white70
        : dark
        ? const Color(0xFF8B6914)
        : ShopTheme.muted;
    final valueColor = light
        ? Colors.white
        : dark
        ? Colors.black87
        : ShopTheme.ink;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(color: labelColor)),
          Flexible(
            child: Text(
              v,
              style: TextStyle(fontWeight: FontWeight.w600, color: valueColor),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the Thank You dialog after an order completes / invoice is paid.
/// Lets the user pick a template, preview, and send on WhatsApp (PNG
/// image via share_plus, or wa.me text fallback). Saves the chosen
/// template on the order for resend.
Future<void> showThankYou(
  BuildContext context,
  ShopStore store, {
  required String orderId,
  required String customerName,
  required String orderNo,
  required double total,
  required String phone,
}) async {
  var template = store.thankYouTemplate;
  final boundaryKey = GlobalKey();
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<Uint8List?> capture() async {
          try {
            final boundary =
                boundaryKey.currentContext?.findRenderObject()
                    as RenderRepaintBoundary?;
            if (boundary == null) return null;
            final image = await boundary.toImage(pixelRatio: 3);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data?.buffer.asUint8List();
          } catch (_) {
            return null;
          }
        }

        Future<void> sendWhatsAppImage() async {
          final png = await capture();
          final text =
              'Assalam-o-Alaikum $customerName! Shukriya — your order $orderNo '
              '(${rs(total)}) is complete. — ${store.profile['name']} '
              '(${store.profile['phone']})';
          if (png != null) {
            await SharePlus.instance.share(
              ShareParams(
                files: [
                  XFile.fromData(
                    png,
                    name: 'thank-you.png',
                    mimeType: 'image/png',
                  ),
                ],
                text: text,
                subject: 'Thank you from ${store.profile['name']}',
              ),
            );
          } else {
            final uri = Uri.parse(waLink(phone, text));
            if (await canLaunchUrl(uri)) await launchUrl(uri);
          }
        }

        return AlertDialog(
          title: const Text('Thank You Card'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final t in ['classic', 'minimal', 'gold'])
                      ChoiceChip(
                        label: Text(
                          t == 'classic'
                              ? 'Classic Navy'
                              : t == 'minimal'
                              ? 'Minimal White'
                              : 'Premium Gold',
                        ),
                        selected: template == t,
                        onSelected: (_) => setState(() => template = t),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                RepaintBoundary(
                  key: boundaryKey,
                  child: ThankYouCard(
                    template: template,
                    customerName: customerName,
                    orderNo: orderNo,
                    total: total,
                    date: Ui.todayKey(),
                    shopName:
                        (store.profile['name'] as String?) ??
                        'Afzal E Services',
                    shopPhone: (store.profile['phone'] as String?) ?? '',
                  ),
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
                store.thankYouTemplate = template;
                if (orderId.isNotEmpty) {
                  await store.update('orders', orderId, {
                    'thankYouTemplate': template,
                  });
                }
                await store.saveProfile();
                await sendWhatsAppImage();
              },
              icon: const Icon(Icons.send),
              label: const Text('Send on WhatsApp'),
            ),
          ],
        );
      },
    ),
  );
}
