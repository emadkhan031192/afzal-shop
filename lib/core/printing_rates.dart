/// Tiered printing rates — pure, testable maths for Afzal E Services Shop.
///
/// Rate card (seeded defaults — editable in Settings → Printing Rates, never
/// hard-coded in the UI):
/// * B&W A4 — pages 1–5: Rs 20/page, pages 6+: Rs 10/page.
/// * Colour A4 — pages 1–5: Rs 25/page, pages 6+: Rs 20/page.
/// "Large" means a large QUANTITY (6+ pages), NOT a paper size.
///
/// Flat-rate switch ("Same rate for all pages"): ON = every page at the
/// first-tier rate (B&W Rs 20, Colour Rs 25). OFF = tiered (first 5 pages
/// at tier 1, the rest at tier 2).
///
/// Example — B&W, 8 pages: tiered = 5×20 + 3×10 = Rs 130;
/// flat = 8×20 = Rs 160. Colour, 8 pages: tiered = 5×25 + 3×20 = Rs 185;
/// flat = 8×25 = Rs 200.
///
/// Minimum charge: a WhatsApp print job costs at least Rs 20, even for a
/// single page. Changing a rate changes FUTURE bills only — old bills keep
/// the total saved on them.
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

/// The four editable tier rates. Defaults are the shop's rate card; the
/// values live in the store (Settings → Printing Rates) and are passed in
/// here — this module never hard-codes a price into a bill.
class PrintRateCard {
  final double bwTier1; // B&W pages 1–5, Rs/page
  final double bwTier2; // B&W pages 6+, Rs/page
  final double colourTier1; // Colour pages 1–5, Rs/page
  final double colourTier2; // Colour pages 6+, Rs/page

  const PrintRateCard({
    this.bwTier1 = 20,
    this.bwTier2 = 10,
    this.colourTier1 = 25,
    this.colourTier2 = 20,
  });

  factory PrintRateCard.fromMap(Map<String, dynamic> map) => PrintRateCard(
    bwTier1: (map['bwTier1'] as num?)?.toDouble() ?? 20,
    bwTier2: (map['bwTier2'] as num?)?.toDouble() ?? 10,
    colourTier1: (map['colourTier1'] as num?)?.toDouble() ?? 25,
    colourTier2: (map['colourTier2'] as num?)?.toDouble() ?? 20,
  );

  Map<String, dynamic> toMap() => {
    'bwTier1': bwTier1,
    'bwTier2': bwTier2,
    'colourTier1': colourTier1,
    'colourTier2': colourTier2,
  };

  double tier1For(PrintKind kind) =>
      kind == PrintKind.bw ? bwTier1 : colourTier1;
  double tier2For(PrintKind kind) =>
      kind == PrintKind.bw ? bwTier2 : colourTier2;
}

/// Result of pricing one print job: the total plus the invoice breakdown
/// lines (each line is a human-readable "N × Rs R = Rs T" row).
class PrintPrice {
  final double total;
  final List<String> lines;
  final int pages;
  final bool minimumApplied;
  const PrintPrice({
    required this.total,
    required this.lines,
    required this.pages,
    this.minimumApplied = false,
  });
}

/// Minimum charge for a WhatsApp print job (Rs).
const kWhatsappMinimumCharge = 20.0;

/// First-tier page count: pages 1–[kTier1Pages] are tier 1, the rest tier 2.
const kTier1Pages = 5;

/// Price one print job.
///
/// [pages] is clamped to >= 0. [flatRate] = the "Same rate for all pages"
/// switch: ON prices every page at the tier-1 rate. [source] applies the
/// Rs 20 WhatsApp minimum charge (Walk-in / USB have no minimum).
PrintPrice computePrintPrice({
  required PrintKind kind,
  required int pages,
  required bool flatRate,
  PrintRateCard rates = const PrintRateCard(),
  PrintSource source = PrintSource.walkIn,
}) {
  final n = pages.clamp(0, 100000);
  final lines = <String>[];
  double total;
  if (n == 0) {
    return const PrintPrice(total: 0, lines: ['No pages'], pages: 0);
  }
  if (flatRate) {
    final rate = rates.tier1For(kind);
    total = rate * n;
    lines.add(
      '$n × Rs ${rate.toStringAsFixed(0)} = Rs ${total.toStringAsFixed(0)} (flat rate)',
    );
  } else {
    final tier1 = n.clamp(0, kTier1Pages);
    final tier2 = n - tier1;
    final r1 = rates.tier1For(kind);
    final r2 = rates.tier2For(kind);
    total = tier1 * r1 + tier2 * r2;
    lines.add(
      '$tier1 × Rs ${r1.toStringAsFixed(0)} = Rs ${(tier1 * r1).toStringAsFixed(0)}',
    );
    if (tier2 > 0) {
      lines.add(
        '$tier2 × Rs ${r2.toStringAsFixed(0)} = Rs ${(tier2 * r2).toStringAsFixed(0)}',
      );
    }
  }
  var minimumApplied = false;
  if (source == PrintSource.whatsapp && total < kWhatsappMinimumCharge) {
    lines.add(
      'Minimum charge (WhatsApp): Rs ${kWhatsappMinimumCharge.toStringAsFixed(0)}',
    );
    total = kWhatsappMinimumCharge;
    minimumApplied = true;
  }
  return PrintPrice(
    total: total,
    lines: lines,
    pages: n,
    minimumApplied: minimumApplied,
  );
}

/// Which tiered kind a print-type string is, if any. Other print types
/// (Photo Print, Photocopy, …) are priced per unit from the legacy rate
/// card and are NOT tiered.
PrintKind? printKindForType(String type) => switch (type) {
  'B/W A4' => PrintKind.bw,
  'Colour A4' => PrintKind.colour,
  _ => null,
};
