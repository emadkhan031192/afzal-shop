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
    QrLabelLayout.small => 34.0,
    QrLabelLayout.medium => 52.0,
    QrLabelLayout.large => 84.0,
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
                    nameSize: nameSize,
                    smallSize: smallSize,
                    qrSize: qrSize,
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

pw.Widget _labelCell(
  QrLabelItem item, {
  required double nameSize,
  required double smallSize,
  required double qrSize,
  required QrLabelOptions options,
  required String shopName,
}) {
  final children = <pw.Widget>[];
  // Code block: QR, Code128 barcode, or both (QR on top, barcode below).
  final showQr = item.codeKind != LabelCodeKind.barcode;
  final showBarcode = item.codeKind != LabelCodeKind.qr;
  if (showQr) {
    children.add(
      pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(),
        data: item.qrData,
        width: qrSize,
        height: qrSize,
      ),
    );
  }
  if (showBarcode) {
    children.add(pw.SizedBox(height: 2));
    children.add(
      pw.BarcodeWidget(
        barcode: pw.Barcode.code128(),
        data: item.code,
        width: qrSize * 1.4,
        height: qrSize * 0.45,
        drawText: false,
      ),
    );
  }
  children.add(pw.SizedBox(height: 2));
  children.add(
    pw.Text(
      item.name,
      style: pw.TextStyle(fontSize: nameSize, fontWeight: pw.FontWeight.bold),
      textAlign: pw.TextAlign.center,
      maxLines: 2,
    ),
  );
  if (options.showCode) {
    children.add(
      pw.Text(
        item.code,
        style: pw.TextStyle(fontSize: smallSize),
        textAlign: pw.TextAlign.center,
      ),
    );
  }
  if (options.showPrice && item.sellPrice > 0) {
    children.add(
      pw.Text(
        rs(item.sellPrice),
        style: pw.TextStyle(fontSize: nameSize, fontWeight: pw.FontWeight.bold),
        textAlign: pw.TextAlign.center,
      ),
    );
  }
  if (options.showShopName) {
    children.add(
      pw.Text(
        shopName,
        style: pw.TextStyle(fontSize: smallSize - 1),
        textAlign: pw.TextAlign.center,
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
