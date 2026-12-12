/// Flat printing rates — pure, testable maths for Afzal E Services Shop.
///
/// Flat rate card (the shop's rule — no tiers, no minimums):
/// * B&W A4 — Rs 20/page, every page.
/// * Colour A4 — Rs 30/page, every page.
/// Total = pages × rate. Single or Duplex — same rate.
///
/// Other print types (Photocopy, Photo, Scanning, …) are priced per unit
/// from the Services List price list, never hard-coded here.
///
/// Changing a rate changes FUTURE bills only — old bills keep the total
/// saved on them.
library;

/// B&W or Colour A4 printing.
enum PrintKind { bw, colour }

extension PrintKindInfo on PrintKind {
  String get label => switch (this) {
    PrintKind.bw => 'B/W A4',
    PrintKind.colour => 'Colour A4',
  };

  /// The print-type string used in the store's rate card / job records.
  String get typeName => label;
}

/// Where a print job came from.
enum PrintSource { whatsapp, walkIn, usb }

extension PrintSourceInfo on PrintSource {
  String get label => switch (this) {
    PrintSource.whatsapp => 'WhatsApp',
    PrintSource.walkIn => 'Walk-in',
    PrintSource.usb => 'USB',
  };
}

/// Flat per-page rate for a print kind: B&W Rs 20, Colour Rs 30.
double printRateForKind(PrintKind kind) => kind == PrintKind.bw ? 20.0 : 30.0;

/// Result of pricing one print job: the total plus the invoice breakdown
/// lines (each line is a human-readable "N × Rs R = Rs T" row).
class PrintPrice {
  final double total;
  final List<String> lines;
  final int pages;
  const PrintPrice({
    required this.total,
    required this.lines,
    required this.pages,
  });
}

/// Price one print job: flat — Total = pages × rate.
///
/// [pages] is clamped to >= 0. The single breakdown line is
/// "N × Rs R = Rs T".
PrintPrice computePrintPrice({required PrintKind kind, required int pages}) {
  final n = pages.clamp(0, 100000);
  if (n == 0) {
    return const PrintPrice(total: 0, lines: ['No pages'], pages: 0);
  }
  final rate = printRateForKind(kind);
  final total = rate * n;
  return PrintPrice(
    total: total,
    lines: [
      '$n × Rs ${rate.toStringAsFixed(0)} = Rs ${total.toStringAsFixed(0)}',
    ],
    pages: n,
  );
}

/// Which flat kind a print-type string is, if any. Other print types
/// (Photo Print, Photocopy, …) are priced per unit from the Services List
/// and are NOT A4 kinds.
PrintKind? printKindForType(String type) => switch (type) {
  'B/W A4' => PrintKind.bw,
  'Colour A4' => PrintKind.colour,
  _ => null,
};
