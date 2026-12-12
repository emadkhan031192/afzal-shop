import 'package:afzal_shop_app/core/printing_rates.dart';
import 'package:flutter_test/flutter_test.dart';

/// Flat printing-rate maths: Total = pages × rate.
/// B&W A4 — Rs 20/page, every page. Colour A4 — Rs 30/page, every page.
/// Single or Duplex — same rate. No tiers, no flat switch, no minimum.
void main() {
  group('flat rates', () {
    test('B&W rate is Rs 20/page', () {
      expect(printRateForKind(PrintKind.bw), 20);
    });

    test('Colour rate is Rs 30/page', () {
      expect(printRateForKind(PrintKind.colour), 30);
    });
  });

  group('B&W A4 flat', () {
    test('1 page = Rs 20', () {
      final p = computePrintPrice(kind: PrintKind.bw, pages: 1);
      expect(p.total, 20);
      expect(p.lines, ['1 × Rs 20 = Rs 20']);
    });

    test('5 pages = Rs 100', () {
      final p = computePrintPrice(kind: PrintKind.bw, pages: 5);
      expect(p.total, 100);
      expect(p.lines, ['5 × Rs 20 = Rs 100']);
    });

    test('8 pages = 8×20 = Rs 160 (no tier switch)', () {
      final p = computePrintPrice(kind: PrintKind.bw, pages: 8);
      expect(p.total, 160);
      expect(p.lines.length, 1);
      expect(p.lines[0], contains('8 × Rs 20'));
    });
  });

  group('Colour A4 flat', () {
    test('1 page = Rs 30', () {
      final p = computePrintPrice(kind: PrintKind.colour, pages: 1);
      expect(p.total, 30);
    });

    test('5 pages = Rs 150', () {
      final p = computePrintPrice(kind: PrintKind.colour, pages: 5);
      expect(p.total, 150);
    });

    test('8 pages = 8×30 = Rs 240', () {
      final p = computePrintPrice(kind: PrintKind.colour, pages: 8);
      expect(p.total, 240);
      expect(p.lines.length, 1);
    });
  });

  test('0 pages = Rs 0, no crash', () {
    final p = computePrintPrice(kind: PrintKind.bw, pages: 0);
    expect(p.total, 0);
    expect(p.pages, 0);
  });

  test('negative pages clamp to 0', () {
    final p = computePrintPrice(kind: PrintKind.bw, pages: -3);
    expect(p.total, 0);
  });

  test('printKindForType maps only the flat A4 types', () {
    expect(printKindForType('B/W A4'), PrintKind.bw);
    expect(printKindForType('Colour A4'), PrintKind.colour);
    expect(printKindForType('Photo Print'), isNull);
    expect(printKindForType('Photocopy'), isNull);
  });
}
