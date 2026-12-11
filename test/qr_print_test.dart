import 'package:afzal_shop_app/core/logic.dart';
import 'package:afzal_shop_app/qr_printing.dart';
import 'package:flutter_test/flutter_test.dart';

/// QR printing system tests (see the QR addition):
/// page-count logic, empty state, and label contents.
void main() {
  List<QrLabelItem> products(int n, {int copies = 1}) => List.generate(
    n,
    (i) => QrLabelItem(
      name: 'Product ${i + 1}',
      code: qrCodeFor(1001 + i),
      sellPrice: 500 + i * 10,
      copies: copies,
    ),
  );

  group('A4 layouts', () {
    test('small = 40/page, medium = 24/page, large = 12/page', () {
      expect(QrLabelLayout.small.labelsPerPage, 40);
      expect(QrLabelLayout.small.columns, 5);
      expect(QrLabelLayout.small.rows, 8);
      expect(QrLabelLayout.medium.labelsPerPage, 24);
      expect(QrLabelLayout.medium.columns, 3);
      expect(QrLabelLayout.medium.rows, 8);
      expect(QrLabelLayout.large.labelsPerPage, 12);
      expect(QrLabelLayout.large.columns, 3);
      expect(QrLabelLayout.large.rows, 4);
    });
  });

  group('page count', () {
    test('42 products at 24/page = 2 pages', () {
      expect(qrPagesNeeded(products(42), QrLabelLayout.medium), 2);
    });

    test('24 products at 24/page = exactly 1 page', () {
      expect(qrPagesNeeded(products(24), QrLabelLayout.medium), 1);
    });

    test('25 products at 24/page = 2 pages', () {
      expect(qrPagesNeeded(products(25), QrLabelLayout.medium), 2);
    });

    test('42 products at 40/page = 2 pages; at 12/page = 4 pages', () {
      expect(qrPagesNeeded(products(42), QrLabelLayout.small), 2);
      expect(qrPagesNeeded(products(42), QrLabelLayout.large), 4);
    });

    test('copies multiply the label count', () {
      // 10 products x 5 copies = 50 labels = 3 pages at 24/page.
      expect(qrPagesNeeded(products(10, copies: 5), QrLabelLayout.medium), 3);
    });

    test('0 products = 0 pages (empty state, no blank PDF)', () {
      expect(qrPagesNeeded([], QrLabelLayout.medium), 0);
      expect(qrPagesNeeded([], QrLabelLayout.small), 0);
      expect(totalLabelCopies([]), 0);
      expect(expandLabelCopies([]), isEmpty);
    });
  });

  group('label contents', () {
    test('a label contains name + code + price + shop name', () {
      const item = QrLabelItem(
        name: 'USB Cable',
        code: 'AES-1001',
        sellPrice: 250,
      );
      final lines = qrLabelLines(item);
      expect(lines, contains('USB Cable'));
      expect(lines, contains('AES-1001'));
      expect(lines, contains('Rs 250'));
      expect(lines, contains('Afzal E Services'));
    });

    test('expandLabelCopies repeats each item per its copies', () {
      const items = [
        QrLabelItem(name: 'A', code: 'AES-1001', sellPrice: 100, copies: 2),
        QrLabelItem(name: 'B', code: 'AES-1002', sellPrice: 200, copies: 1),
      ];
      final expanded = expandLabelCopies(items);
      expect(expanded.length, 3);
      expect(expanded.map((e) => e.name), ['A', 'A', 'B']);
    });
  });

  group('PDF generation', () {
    test('42 products produce a non-empty multi-page A4 PDF', () async {
      final pdf = await buildQrLabelsPdf(
        items: products(42),
        layout: QrLabelLayout.medium,
      );
      expect(pdf, isNotNull);
      expect(pdf!.lengthInBytes, greaterThan(1000));
    });

    test('0 products produce null (no blank PDF)', () async {
      final pdf = await buildQrLabelsPdf(
        items: [],
        layout: QrLabelLayout.medium,
      );
      expect(pdf, isNull);
    });
  });
}
