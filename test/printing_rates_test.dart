import 'package:afzal_shop_app/core/printing_rates.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tiered printing-rate maths (Phase 3): B&W 20/10, Colour 25/20,
/// first 5 pages at tier 1, rest at tier 2; flat = every page at tier 1;
/// WhatsApp minimum Rs 20.
void main() {
  const rates = PrintRateCard();

  group('B&W A4 tiered', () {
    test('1 page = Rs 20', () {
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 1,
        flatRate: false,
        rates: rates,
      );
      expect(p.total, 20);
      expect(p.lines, ['1 × Rs 20 = Rs 20']);
    });

    test('5 pages = Rs 100', () {
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 5,
        flatRate: false,
        rates: rates,
      );
      expect(p.total, 100);
    });

    test('8 pages tiered = 5×20 + 3×10 = Rs 130', () {
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 8,
        flatRate: false,
        rates: rates,
      );
      expect(p.total, 130);
      expect(p.lines.length, 2);
      expect(p.lines[0], contains('5 × Rs 20'));
      expect(p.lines[1], contains('3 × Rs 10'));
    });

    test('8 pages flat = 8×20 = Rs 160', () {
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 8,
        flatRate: true,
        rates: rates,
      );
      expect(p.total, 160);
      expect(p.lines.length, 1);
    });
  });

  group('Colour A4', () {
    test('8 pages tiered = 5×25 + 3×20 = Rs 185', () {
      final p = computePrintPrice(
        kind: PrintKind.colour,
        pages: 8,
        flatRate: false,
        rates: rates,
      );
      expect(p.total, 185);
    });

    test('8 pages flat = 8×25 = Rs 200', () {
      final p = computePrintPrice(
        kind: PrintKind.colour,
        pages: 8,
        flatRate: true,
        rates: rates,
      );
      expect(p.total, 200);
    });

    test('1 page colour = Rs 25', () {
      final p = computePrintPrice(
        kind: PrintKind.colour,
        pages: 1,
        flatRate: false,
        rates: rates,
      );
      expect(p.total, 25);
    });
  });

  group('WhatsApp minimum charge', () {
    test('1 page B&W via WhatsApp is still Rs 20 (at the minimum)', () {
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 1,
        flatRate: false,
        rates: rates,
        source: PrintSource.whatsapp,
      );
      expect(p.total, 20);
      expect(p.minimumApplied, isFalse); // 20 already meets the minimum
    });

    test('a sub-Rs-20 job is raised to Rs 20 on WhatsApp', () {
      const cheap = PrintRateCard(
        bwTier1: 5,
        bwTier2: 2,
        colourTier1: 5,
        colourTier2: 2,
      );
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 1,
        flatRate: false,
        rates: cheap,
        source: PrintSource.whatsapp,
      );
      expect(p.total, 20);
      expect(p.minimumApplied, isTrue);
    });

    test('walk-in has no minimum', () {
      const cheap = PrintRateCard(
        bwTier1: 5,
        bwTier2: 2,
        colourTier1: 5,
        colourTier2: 2,
      );
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 1,
        flatRate: false,
        rates: cheap,
        source: PrintSource.walkIn,
      );
      expect(p.total, 5);
      expect(p.minimumApplied, isFalse);
    });
  });

  group('rate card is editable, not hard-coded', () {
    test('custom rates change future prices', () {
      const custom = PrintRateCard(
        bwTier1: 30,
        bwTier2: 15,
        colourTier1: 40,
        colourTier2: 30,
      );
      final p = computePrintPrice(
        kind: PrintKind.bw,
        pages: 8,
        flatRate: false,
        rates: custom,
      );
      expect(p.total, 5 * 30 + 3 * 15);
    });

    test('round-trips through a map (store persistence)', () {
      const card = PrintRateCard(
        bwTier1: 22,
        bwTier2: 11,
        colourTier1: 27,
        colourTier2: 21,
      );
      final restored = PrintRateCard.fromMap(card.toMap());
      expect(restored.bwTier1, 22);
      expect(restored.bwTier2, 11);
      expect(restored.colourTier1, 27);
      expect(restored.colourTier2, 21);
    });
  });

  test('0 pages = Rs 0, no crash', () {
    final p = computePrintPrice(
      kind: PrintKind.bw,
      pages: 0,
      flatRate: false,
      rates: rates,
    );
    expect(p.total, 0);
  });

  test('printKindForType maps only the tiered A4 types', () {
    expect(printKindForType('B/W A4'), PrintKind.bw);
    expect(printKindForType('Colour A4'), PrintKind.colour);
    expect(printKindForType('Photo Print'), isNull);
    expect(printKindForType('Photocopy'), isNull);
  });
}
