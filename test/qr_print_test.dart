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

  group('manual labels mix with stock labels', () {
    test('a manual label with 5 copies counts as 5 labels', () {
      const manual = QrLabelItem(
        name: 'Service — CV Design',
        code: 'AES-9001',
        sellPrice: 500,
        copies: 5,
      );
      expect(totalLabelCopies([manual]), 5);
      // 20 stock products + 1 manual label x5 = 25 labels = 2 pages at 24.
      final mixed = [...products(20), manual];
      expect(totalLabelCopies(mixed), 25);
      expect(qrPagesNeeded(mixed, QrLabelLayout.medium), 2);
    });

    test('42 stock products + a 5-copy manual label = 47 labels, 2 pages', () {
      const manual = QrLabelItem(
        name: 'Reprint — damaged label',
        code: 'AES-1001',
        sellPrice: 250,
        copies: 5,
      );
      final mixed = [...products(42), manual];
      expect(totalLabelCopies(mixed), 47);
      expect(qrPagesNeeded(mixed, QrLabelLayout.medium), 2);
      expect(qrPagesNeeded(mixed, QrLabelLayout.small), 2);
      expect(qrPagesNeeded(mixed, QrLabelLayout.large), 4);
    });

    test('custom QR label carries its own qrData, not the code', () {
      const custom = QrLabelItem(
        name: 'Afzal E Services',
        code: 'Custom QR',
        sellPrice: 0,
        qrData: kShopWhatsAppQr,
      );
      expect(custom.qrData, 'https://wa.me/923161185662');
      expect(custom.code, 'Custom QR');
      // Shop WhatsApp QR constant points at 03161185662.
      expect(kShopWhatsAppQr, contains('923161185662'));
    });
  });

  group('label code kinds', () {
    test('barcode and both kinds keep the same page count', () {
      const items = [
        QrLabelItem(
          name: 'A',
          code: 'AES-1001',
          sellPrice: 100,
          codeKind: LabelCodeKind.barcode,
        ),
        QrLabelItem(
          name: 'B',
          code: 'AES-1002',
          sellPrice: 200,
          codeKind: LabelCodeKind.both,
        ),
      ];
      expect(totalLabelCopies(items), 2);
      expect(qrPagesNeeded(items, QrLabelLayout.large), 1);
    });

    test('label lines honour the toggles', () {
      const item = QrLabelItem(
        name: 'USB Cable',
        code: 'AES-1001',
        sellPrice: 250,
      );
      expect(
        qrLabelLines(item, options: const QrLabelOptions(showPrice: false)),
        ['USB Cable', 'AES-1001', 'Afzal E Services'],
      );
      expect(
        qrLabelLines(
          item,
          options: const QrLabelOptions(showCode: false, showShopName: false),
        ),
        ['USB Cable', 'Rs 250'],
      );
      // A zero-price custom label prints no price line.
      const custom = QrLabelItem(
        name: 'Afzal E Services',
        code: 'Custom QR',
        sellPrice: 0,
        qrData: kShopWhatsAppQr,
      );
      expect(qrLabelLines(custom), [
        'Afzal E Services',
        'Custom QR',
        'Afzal E Services',
      ]);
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

    test('barcode and both labels produce a PDF', () async {
      final pdf = await buildQrLabelsPdf(
        items: const [
          QrLabelItem(
            name: 'Barcode item',
            code: 'AES-1001',
            sellPrice: 100,
            codeKind: LabelCodeKind.barcode,
          ),
          QrLabelItem(
            name: 'Both item',
            code: 'AES-1002',
            sellPrice: 200,
            codeKind: LabelCodeKind.both,
          ),
        ],
        layout: QrLabelLayout.large,
      );
      expect(pdf, isNotNull);
      expect(pdf!.lengthInBytes, greaterThan(1000));
    });

    test('custom QR label produces a PDF', () async {
      final pdf = await buildQrLabelsPdf(
        items: const [
          QrLabelItem(
            name: 'Afzal E Services',
            code: 'Custom QR',
            sellPrice: 0,
            qrData: kShopWhatsAppQr,
          ),
        ],
        layout: QrLabelLayout.large,
      );
      expect(pdf, isNotNull);
      expect(pdf!.lengthInBytes, greaterThan(1000));
    });

    test('toggles off still produce a PDF', () async {
      final pdf = await buildQrLabelsPdf(
        items: products(3),
        layout: QrLabelLayout.medium,
        options: const QrLabelOptions(
          showPrice: false,
          showCode: false,
          showShopName: false,
          cutGuides: false,
        ),
      );
      expect(pdf, isNotNull);
      expect(pdf!.lengthInBytes, greaterThan(1000));
    });
  });

  group('v16.1 small-label + barcode fixes', () {
    test('small label cell width is A4 width / 5 columns', () {
      // A4 = 595.28 pt wide, 18 pt margin each side → (595.28-36)/5.
      expect(qrLabelCellWidth(QrLabelLayout.small), closeTo(111.86, 0.01));
      expect(qrLabelCellWidth(QrLabelLayout.medium), closeTo(186.43, 0.01));
      expect(qrLabelCellWidth(QrLabelLayout.large), closeTo(186.43, 0.01));
    });

    test('small labels allow 3 name lines, medium/large 2', () {
      expect(qrLabelNameMaxLines(QrLabelLayout.small), 3);
      expect(qrLabelNameMaxLines(QrLabelLayout.medium), 2);
      expect(qrLabelNameMaxLines(QrLabelLayout.large), 2);
    });

    test('small layout with a long name + barcode builds a PDF', () async {
      final pdf = await buildQrLabelsPdf(
        items: const [
          QrLabelItem(
            name: 'Micro USB Cable Fast Charging Data Cable 1 Meter Long',
            code: 'AES-1001',
            sellPrice: 250,
            copies: 3,
            codeKind: LabelCodeKind.both,
          ),
        ],
        layout: QrLabelLayout.small,
      );
      expect(pdf, isNotNull);
      expect(pdf!.lengthInBytes, greaterThan(1000));
    });

    test('barcode-only small labels build a PDF', () async {
      final pdf = await buildQrLabelsPdf(
        items: const [
          QrLabelItem(
            name: 'USB Cable',
            code: 'AES-1001',
            sellPrice: 250,
            copies: 2,
            codeKind: LabelCodeKind.barcode,
          ),
        ],
        layout: QrLabelLayout.small,
      );
      expect(pdf, isNotNull);
      expect(pdf!.lengthInBytes, greaterThan(1000));
    });

    test('manual copies multiply the page count', () {
      // 1 manual label x 45 copies at 40/page = 2 pages.
      const manual = QrLabelItem(
        name: 'Manual Label',
        code: 'AES-1001',
        sellPrice: 100,
        copies: 45,
      );
      expect(qrPagesNeeded([manual], QrLabelLayout.small), 2);
      expect(totalLabelCopies([manual]), 45);
    });
  });
}
