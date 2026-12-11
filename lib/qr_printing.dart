import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/logic.dart';

/// Builds a real multi-page A4 PDF of QR / barcode labels with the `pdf`
/// package.
///
/// * Every label contains: QR code and/or Code128 barcode (product code,
///   AES-#### — or custom text for custom labels), product name, product
///   code, sell price in Rs, and the shop name — each line honouring
///   [options] (Show Price / Show Code / Show Shop Name / Cut Border).
/// * Labels are merged onto A4 pages at the chosen layout — never one
///   label per page.
/// * Barcode uses the `pdf` package's own Code128 support — no extra
///   dependency, so the offline build is unaffected. "Both" prints the QR
///   on top and the Code128 barcode below it (best on the Large layout).
/// * SMALL layout (40/page, v16.1 fix): labels are STACKED — QR on top,
///   full-width text below (name up to 3 lines, code / shop name never
///   wrap), never side-by-side, so long names are not cut to "Micro USB…".
/// * BARCODE (v16.1 fix): the barcode is a FULL-WIDTH strip at the
///   BOTTOM of the label (info on top, barcode strip below) with its real
///   Code128 height and a quiet zone — never a narrow stretched/fake
///   pattern squeezed beside the text.
/// * Returns `null` when [items] expands to zero labels, so the UI shows
///   an empty state instead of producing a blank PDF.
Future<Uint8List?> buildQrLabelsPdf({
  required List<QrLabelItem> items,
  required QrLabelLayout layout,
  QrLabelOptions options = const QrLabelOptions(),
  String shopName = 'Afzal E Services',
}) async {
  final labels = expandLabelCopies(items);
  if (labels.isEmpty) return null;

  final doc = pw.Document();
  final perPage = layout.labelsPerPage;
  final nameSize = switch (layout) {
    QrLabelLayout.small => 7.0,
    QrLabelLayout.medium => 10.0,
    QrLabelLayout.large => 13.0,
  };
  final smallSize = switch (layout) {
    QrLabelLayout.small => 6.0,
    QrLabelLayout.medium => 8.0,
    QrLabelLayout.large => 10.0,
  };
  final qrSize = switch (layout) {
    QrLabelLayout.small => 30.0,
    QrLabelLayout.medium => 52.0,
    QrLabelLayout.large => 84.0,
  };
  // Full-width barcode strip: the whole label width minus cell padding.
  // Height is a real Code128 height (tall enough to scan), not stretched.
  final barcodeHeight = switch (layout) {
    QrLabelLayout.small => 14.0,
    QrLabelLayout.medium => 20.0,
    QrLabelLayout.large => 30.0,
  };

  for (var start = 0; start < labels.length; start += perPage) {
    final pageLabels = labels.sublist(
      start,
      (start + perPage).clamp(0, labels.length),
    );
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(18),
        build: (pw.Context ctx) {
          final rows = <pw.Widget>[];
          for (var r = 0; r < layout.rows; r++) {
            final cells = <pw.Widget>[];
            for (var c = 0; c < layout.columns; c++) {
              final idx = r * layout.columns + c;
              if (idx < pageLabels.length) {
                cells.add(
                  _labelCell(
                    pageLabels[idx],
                    layout: layout,
                    nameSize: nameSize,
                    smallSize: smallSize,
                    qrSize: qrSize,
                    barcodeHeight: barcodeHeight,
                    options: options,
                    shopName: shopName,
                  ),
                );
              } else {
                cells.add(pw.Expanded(child: pw.SizedBox()));
              }
            }
            rows.add(pw.Expanded(child: pw.Row(children: cells)));
          }
          return pw.Column(children: rows);
        },
      ),
    );
  }
  return doc.save();
}

/// Usable width (points) of one label cell on an A4 page at [layout],
/// given the 18 pt page margin used by [buildQrLabelsPdf]. Pure, so tests
/// can assert the barcode strip really spans the full label width.
double qrLabelCellWidth(QrLabelLayout layout) =>
    (PdfPageFormat.a4.width - 36) / layout.columns;

/// Name lines on a small label: up to 3, so long names wrap instead of
/// being cut. Medium/large labels have room for 2 lines.
int qrLabelNameMaxLines(QrLabelLayout layout) =>
    layout == QrLabelLayout.small ? 3 : 2;

pw.Widget _labelCell(
  QrLabelItem item, {
  required QrLabelLayout layout,
  required double nameSize,
  required double smallSize,
  required double qrSize,
  required double barcodeHeight,
  required QrLabelOptions options,
  required String shopName,
}) {
  final showQr = item.codeKind != LabelCodeKind.barcode;
  final showBarcode = item.codeKind != LabelCodeKind.qr;
  // Cell padding is 4 pt each side: the barcode strip spans the rest.
  final barcodeWidth = qrLabelCellWidth(layout) - 8;

  // --- info block (on top): QR, then full-width stacked text ---
  final info = <pw.Widget>[];
  if (showQr) {
    info.add(
      pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(),
        data: item.qrData,
        width: qrSize,
        height: qrSize,
      ),
    );
    info.add(pw.SizedBox(height: 2));
  }
  info.add(
    pw.Text(
      item.name,
      style: pw.TextStyle(fontSize: nameSize, fontWeight: pw.FontWeight.bold),
      textAlign: pw.TextAlign.center,
      maxLines: qrLabelNameMaxLines(layout),
    ),
  );
  if (options.showCode) {
    info.add(
      pw.Text(
        item.code,
        style: pw.TextStyle(fontSize: smallSize),
        textAlign: pw.TextAlign.center,
        maxLines: 1,
        softWrap: false, // code / shop never wrap — no cut-off text
      ),
    );
  }
  if (options.showPrice && item.sellPrice > 0) {
    info.add(
      pw.Text(
        rs(item.sellPrice),
        style: pw.TextStyle(fontSize: nameSize, fontWeight: pw.FontWeight.bold),
        textAlign: pw.TextAlign.center,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
  if (options.showShopName) {
    info.add(
      pw.Text(
        shopName,
        style: pw.TextStyle(fontSize: smallSize - 1),
        textAlign: pw.TextAlign.center,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }

  final children = <pw.Widget>[
    pw.Column(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: info,
    ),
  ];
  // --- barcode strip (at the bottom, full width) ---
  // Real Code128 via the pdf package, with a quiet zone (horizontal
  // padding) so scanners read it. Never a fake/stretched bar pattern.
  if (showBarcode) {
    children.add(pw.Spacer());
    children.add(
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4),
        child: pw.BarcodeWidget(
          barcode: pw.Barcode.code128(),
          data: item.code,
          width: barcodeWidth,
          height: barcodeHeight,
          drawText: false,
        ),
      ),
    );
  }
  final inner = pw.Column(
    mainAxisAlignment: pw.MainAxisAlignment.center,
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: children,
  );
  final padded = pw.Padding(padding: const pw.EdgeInsets.all(4), child: inner);
  return pw.Expanded(
    child: options.cutGuides
        ? pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
            ),
            child: padded,
          )
        : padded,
  );
}
