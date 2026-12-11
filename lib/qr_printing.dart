import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/logic.dart';

/// Builds a real multi-page A4 PDF of QR labels with the `pdf` package.
///
/// * Every label contains: QR code (product code, AES-####), product name,
///   product code, sell price in Rs, and the shop name.
/// * Labels are merged onto A4 pages at the chosen layout — never one
///   label per page.
/// * Returns `null` when [items] expands to zero labels, so the UI shows
///   an empty state instead of producing a blank PDF.
Future<Uint8List?> buildQrLabelsPdf({
  required List<QrLabelItem> items,
  required QrLabelLayout layout,
  bool cutGuides = true,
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
                    cutGuides: cutGuides,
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
  required bool cutGuides,
  required String shopName,
}) {
  final inner = pw.Column(
    mainAxisAlignment: pw.MainAxisAlignment.center,
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(),
        data: item.code,
        width: qrSize,
        height: qrSize,
      ),
      pw.SizedBox(height: 2),
      pw.Text(
        item.name,
        style: pw.TextStyle(fontSize: nameSize, fontWeight: pw.FontWeight.bold),
        textAlign: pw.TextAlign.center,
        maxLines: 2,
      ),
      pw.Text(
        item.code,
        style: pw.TextStyle(fontSize: smallSize),
        textAlign: pw.TextAlign.center,
      ),
      pw.Text(
        rs(item.sellPrice),
        style: pw.TextStyle(fontSize: nameSize, fontWeight: pw.FontWeight.bold),
        textAlign: pw.TextAlign.center,
      ),
      pw.Text(
        shopName,
        style: pw.TextStyle(fontSize: smallSize - 1),
        textAlign: pw.TextAlign.center,
      ),
    ],
  );
  final padded = pw.Padding(padding: const pw.EdgeInsets.all(4), child: inner);
  return pw.Expanded(
    child: cutGuides
        ? pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
            ),
            child: padded,
          )
        : padded,
  );
}
