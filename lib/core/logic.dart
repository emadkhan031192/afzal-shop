/// Pure business logic for Afzal E Services Shop.
///
/// Everything here is a pure function (no Firebase, no Flutter widgets) so it
/// can be unit-tested in `test/logic_test.dart`.
///
/// Money rule (mirrors v15):
/// * Product / service / printing sale: the amount the customer pays is both
///   turnover and profit contribution is (sell - buy) * qty. The full amount
///   counts as turnover; profit is the margin.
/// * Online transaction (Easypaisa/JazzCash/Bank) and mobile recharge: the
///   full sent amount counts as TURNOVER, but only the commission counts as
///   PROFIT. Commission = amount / 1000 * ratePer1000.
///   v15 defaults: send Rs 10 / 1000, withdraw Rs 20 / 1000.
library;

/// Formats a shop QR / barcode code: `AES-####` (e.g. AES-1001).
String qrCodeFor(int number) => 'AES-${number.toString().padLeft(4, '0')}';

/// True when [code] matches the `AES-####` format (4+ digits).
bool isValidQrCode(String code) =>
    RegExp(r'^AES-\d{4,}$').hasMatch(code.trim().toUpperCase());

/// Next QR number from the existing codes: max numeric suffix + 1,
/// starting at 1001 when there are none.
int nextQrNumber(Iterable<String> existingCodes) {
  var max = 1000;
  for (final c in existingCodes) {
    final m = RegExp(r'AES-(\d+)').firstMatch(c.toUpperCase());
    if (m != null) {
      final n = int.tryParse(m.group(1)!);
      if (n != null && n > max) max = n;
    }
  }
  return max + 1;
}

/// Commission earned on an online transaction or recharge.
/// [amount] is the amount sent/topped up, [ratePer1000] is Rs per Rs 1000
/// (v15 defaults: send 10, withdraw 20).
double commissionFor(double amount, double ratePer1000) {
  if (amount <= 0 || ratePer1000 <= 0) return 0;
  return double.parse((amount / 1000 * ratePer1000).toStringAsFixed(2));
}

/// Result of splitting one sale line into turnover and profit.
class TurnoverProfit {
  final double turnover;
  final double profit;
  const TurnoverProfit(this.turnover, this.profit);
}

/// Split a sale line into turnover and profit.
///
/// [kind] is one of: 'product', 'service', 'printing', 'custom', 'online',
/// 'recharge'.
/// * online / recharge: turnover = full [amount], profit = commission only.
/// * product: turnover = sell*qty, profit = (sell-buy)*qty.
/// * service / printing / custom: turnover = amount, profit = amount (no buy
///   cost recorded in v15 — the whole fee is the shop's earning).
TurnoverProfit turnoverProfitFor({
  required String kind,
  required double amount,
  double buy = 0,
  double sell = 0,
  int qty = 1,
  double ratePer1000 = 10,
}) {
  switch (kind) {
    case 'online':
    case 'recharge':
      return TurnoverProfit(amount, commissionFor(amount, ratePer1000));
    case 'product':
      return TurnoverProfit(
        sell * qty,
        double.parse(((sell - buy) * qty).toStringAsFixed(2)),
      );
    case 'service':
    case 'printing':
    case 'custom':
      return TurnoverProfit(amount, amount);
    default:
      return TurnoverProfit(amount, amount);
  }
}

/// Duplicate-sale guard.
///
/// Returns true when a sale may be created for [orderId]: i.e. no existing
/// sale in [existingSaleOrderIds] already references that order. A sale must
/// never be created twice for the same orderId — marking an order Completed
/// twice, or re-saving an invoice, must not double-count revenue.
bool canCreateSaleForOrder(
  String orderId,
  Iterable<String> existingSaleOrderIds,
) {
  if (orderId.isEmpty) return true; // ad-hoc sale, no order attached
  return !existingSaleOrderIds.contains(orderId);
}

/// To-do progress: returns (done, total).
({int done, int total}) todoProgress(Iterable<bool> doneFlags) {
  var done = 0;
  var total = 0;
  for (final d in doneFlags) {
    total++;
    if (d) done++;
  }
  return (done: done, total: total);
}

/// To-do progress as a 0.0–1.0 fraction (0 when there are no tasks).
double todoProgressFraction(Iterable<bool> doneFlags) {
  final p = todoProgress(doneFlags);
  if (p.total == 0) return 0;
  return p.done / p.total;
}

/// True when a stock item is low stock (v15 rule: qty <= 2).
bool isLowStock(int qty) => qty <= 2;

/// True when a stock item is dead stock: no sale in the last 90 days.
/// [lastSoldAt] falls back to the item's created date when never sold.
bool isDeadStock(DateTime lastSoldAt, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  return ref.difference(lastSoldAt).inDays >= 90;
}

/// Cash-day closing: closing = opening + income - expenses.
double closingAmount({
  required double opening,
  required double income,
  required double expenses,
}) => double.parse((opening + income - expenses).toStringAsFixed(2));

/// Pakistani mobile number normalised for wa.me: strips spaces/dashes,
/// converts a leading 0 to the 92 country code.
String waNumber(String raw) {
  var d = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.startsWith('0')) d = '92${d.substring(1)}';
  if (d.length == 10 && !d.startsWith('92')) d = '92$d';
  return d;
}

/// WhatsApp link for a message to [rawPhone].
String waLink(String rawPhone, String message) =>
    'https://wa.me/${waNumber(rawPhone)}?text=${Uri.encodeComponent(message)}';

/// Formats an amount as `Rs 1,234` (no decimals when whole).
String rs(double amount) {
  final whole = amount == amount.truncateToDouble();
  final s = whole ? amount.toInt().toString() : amount.toStringAsFixed(2);
  final parts = s.split('.');
  final digits = parts[0];
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  if (parts.length > 1) buf.write('.${parts[1]}');
  return 'Rs ${buf.toString()}';
}

// ---------------------------------------------------------------------------
// QR label printing (A4 sheets)
// ---------------------------------------------------------------------------

/// One label on an A4 sheet: which product, and how many copies of it.
///
/// [qrData] is what the QR code encodes — defaults to [code] for stock
/// labels; custom labels (e.g. the shop WhatsApp QR) set it to a link.
/// [codeKind] picks QR Code, Barcode (Code128), or Both on the label.
class QrLabelItem {
  final String name;
  final String code; // AES-#### product code (or a short label for custom)
  final double sellPrice;
  final int copies;
  final String qrData;
  final LabelCodeKind codeKind;
  const QrLabelItem({
    required this.name,
    required this.code,
    required this.sellPrice,
    this.copies = 1,
    String? qrData,
    this.codeKind = LabelCodeKind.qr,
  }) : qrData = qrData ?? code;
}

/// What the code on a label looks like: QR, Code128 barcode, or both.
enum LabelCodeKind { qr, barcode, both }

extension LabelCodeKindInfo on LabelCodeKind {
  String get label => switch (this) {
    LabelCodeKind.qr => 'QR Code',
    LabelCodeKind.barcode => 'Barcode (Code128)',
    LabelCodeKind.both => 'Both (QR + Barcode)',
  };

  /// Short label for the per-row dropdown on narrow screens.
  String get shortLabel => switch (this) {
    LabelCodeKind.qr => 'QR',
    LabelCodeKind.barcode => 'Barcode',
    LabelCodeKind.both => 'Both',
  };
}

/// Toggles applied to every label in the print queue.
class QrLabelOptions {
  final bool showPrice;
  final bool showCode;
  final bool showShopName;
  final bool cutGuides;
  const QrLabelOptions({
    this.showPrice = true,
    this.showCode = true,
    this.showShopName = true,
    this.cutGuides = true,
  });

  QrLabelOptions copyWith({
    bool? showPrice,
    bool? showCode,
    bool? showShopName,
    bool? cutGuides,
  }) => QrLabelOptions(
    showPrice: showPrice ?? this.showPrice,
    showCode: showCode ?? this.showCode,
    showShopName: showShopName ?? this.showShopName,
    cutGuides: cutGuides ?? this.cutGuides,
  );
}

/// Ready-made shop QR: opens WhatsApp to the shop number 03161185662.
const kShopWhatsAppQr = 'https://wa.me/923161185662';

/// A4 label layouts. Labels are merged onto A4 pages — never one label
/// per page.
enum QrLabelLayout {
  small, // 40 per A4 (5 cols x 8 rows) — small shelf/bin labels
  medium, // 24 per A4 (3 cols x 8 rows) — default, recommended
  large, // 12 per A4 (3 cols x 4 rows) — large items / display
}

extension QrLabelLayoutInfo on QrLabelLayout {
  int get columns => switch (this) {
    QrLabelLayout.small => 5,
    QrLabelLayout.medium => 3,
    QrLabelLayout.large => 3,
  };
  int get rows => switch (this) {
    QrLabelLayout.small => 8,
    QrLabelLayout.medium => 8,
    QrLabelLayout.large => 4,
  };
  int get labelsPerPage => columns * rows;
  String get label => switch (this) {
    QrLabelLayout.small => 'Small — 40 per A4 (5×8)',
    QrLabelLayout.medium => 'Medium — 24 per A4 (3×8) ★ recommended',
    QrLabelLayout.large => 'Large — 12 per A4 (3×4)',
  };
}

/// Total label copies across a selection (copies add up).
int totalLabelCopies(Iterable<QrLabelItem> items) =>
    items.fold(0, (a, e) => a + e.copies);

/// How many A4 pages the selection needs at [layout].
/// 0 items → 0 pages (empty state: no blank PDF is produced).
int qrPagesNeeded(Iterable<QrLabelItem> items, QrLabelLayout layout) {
  final total = totalLabelCopies(items);
  if (total <= 0) return 0;
  return (total / layout.labelsPerPage).ceil();
}

/// Flat list of labels to print, one entry per copy, in order.
List<QrLabelItem> expandLabelCopies(Iterable<QrLabelItem> items) {
  final out = <QrLabelItem>[];
  for (final item in items) {
    for (var i = 0; i < item.copies; i++) {
      out.add(
        QrLabelItem(
          name: item.name,
          code: item.code,
          sellPrice: item.sellPrice,
          copies: 1,
          qrData: item.qrData,
          codeKind: item.codeKind,
        ),
      );
    }
  }
  return out;
}

/// The exact text lines printed on one label. Kept as a pure function so
/// tests can assert a label contains name + code + price without parsing
/// PDF bytes. Every label carries: QR data (= product code), product name,
/// product code, sell price in Rs, and the shop name — each line honouring
/// [options] (a label with sell price 0, e.g. the shop WhatsApp QR, prints
/// no price line).
List<String> qrLabelLines(
  QrLabelItem item, {
  String shopName = 'Afzal E Services',
  QrLabelOptions options = const QrLabelOptions(),
}) {
  final lines = <String>[item.name];
  if (options.showCode) lines.add(item.code);
  if (options.showPrice && item.sellPrice > 0) lines.add(rs(item.sellPrice));
  if (options.showShopName) lines.add(shopName);
  return lines;
}
