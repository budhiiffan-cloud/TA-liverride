import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class TouringPdfData {
  const TouringPdfData({
    required this.startPoint,
    required this.destination,
    required this.distanceMeters,
    required this.startedAt,
    required this.completedAt,
    required this.photos,
    required this.checkpointNames,
    this.routeMapImage,
  });

  final String startPoint;
  final String destination;
  final double? distanceMeters;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final List<Uint8List> photos;
  final List<String> checkpointNames;
  final Uint8List? routeMapImage;
}

class PdfExportService {
  const PdfExportService();

  Future<Uint8List> generateTouringPoster(TouringPdfData data) async {
    if (data.photos.isEmpty) {
      throw StateError('Minimal satu foto diperlukan untuk membuat PDF.');
    }

    final document = pw.Document();
    final images = data.photos.take(4).map(pw.MemoryImage.new).toList();
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(18),
        build: (context) => pw.Container(
          color: PdfColors.grey100,
          padding: const pw.EdgeInsets.all(16),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'TOURING',
                style: pw.TextStyle(
                  fontSize: 28,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.blue900,
                  letterSpacing: 3,
                ),
              ),
              pw.SizedBox(
                height: 56,
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  alignment: pw.Alignment.centerLeft,
                  child: pw.SizedBox(
                    width: 748,
                    child: pw.Text(
                      '${data.startPoint} - ${data.destination}',
                      style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              pw.SizedBox(height: 10),
              pw.Text(
                'Capture the Moment',
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.blue700,
                ),
              ),
              pw.SizedBox(height: 8),
              _photoGrid(images),
              pw.SizedBox(height: 10),
              _divider(),
              pw.SizedBox(height: 10),
              pw.Row(
                children: [
                  _summaryCard(
                    'JARAK TEMPUH',
                    _formatDistance(data.distanceMeters),
                    PdfColors.blue700,
                  ),
                  pw.SizedBox(width: 10),
                  _summaryCard(
                    'TANGGAL',
                    _formatDate(data.startedAt),
                    PdfColors.orange700,
                  ),
                  pw.SizedBox(width: 10),
                  _summaryCard(
                    'DURASI PERJALANAN',
                    _formatTripDuration(data.startedAt, data.completedAt),
                    PdfColors.green700,
                  ),
                ],
              ),
              if (data.checkpointNames.isNotEmpty) ...[
                pw.SizedBox(height: 10),
                pw.Text(
                  'Jejak Perjalanan',
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue900,
                  ),
                ),
                pw.SizedBox(height: 6),
                pw.Expanded(
                  child: pw.Container(
                    width: double.infinity,
                    child: data.routeMapImage != null
                        ? pw.Image(
                            pw.MemoryImage(data.routeMapImage!),
                            fit: pw.BoxFit.contain,
                          )
                        : pw.Center(
                            child: _routeIllustration(data.checkpointNames),
                          ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return document.save();
  }

  pw.Widget _photoGrid(List<pw.MemoryImage> images) {
    final onePhoto = images.length == 1;
    final height = images.length <= 2 ? 112.0 : 60.0;
    return pw.Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final image in images)
          pw.Container(
            width: onePhoto ? 748 : 365,
            height: height,
            decoration: pw.BoxDecoration(
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
              border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
            ),
            child: pw.ClipRRect(
              horizontalRadius: 10,
              verticalRadius: 10,
              child: pw.Image(image, fit: pw.BoxFit.cover),
            ),
          ),
      ],
    );
  }

  pw.Widget _summaryCard(String label, String value, PdfColor accentColor) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: pw.BoxDecoration(
          color: PdfColors.white,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
          border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              children: [
                pw.Container(
                  width: 8,
                  height: 8,
                  decoration: pw.BoxDecoration(
                    color: accentColor,
                    shape: pw.BoxShape.circle,
                  ),
                ),
                pw.SizedBox(width: 6),
                pw.Text(
                  label,
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  pw.Widget _divider() {
    return pw.Container(height: 0.8, color: PdfColors.grey300);
  }

  pw.Widget _routeIllustration(List<String> names) {
    return pw.Column(
      children: [
        pw.CustomPaint(
          size: const PdfPoint(750, 38),
          painter: (canvas, size) {
            final count = names.length;
            final spacing = count == 1 ? 0.0 : (size.x - 30) / (count - 1);
            final points = List.generate(count, (index) {
              final x = count == 1 ? size.x / 2 : 15 + (spacing * index);
              final y = index.isEven ? 13.0 : 25.0;
              return PdfPoint(x, y);
            });
            canvas
              ..setStrokeColor(PdfColors.blue700)
              ..setLineWidth(2);
            for (var index = 0; index < points.length - 1; index++) {
              canvas.drawLine(
                points[index].x,
                points[index].y,
                points[index + 1].x,
                points[index + 1].y,
              );
            }
            canvas.strokePath();
            canvas.setFillColor(PdfColors.orange700);
            for (final point in points) {
              canvas.drawEllipse(point.x, point.y, 4, 4);
              canvas.fillPath();
            }
          },
        ),
        pw.Row(
          children: [
            for (final name in names)
              pw.Expanded(
                child: pw.Text(
                  name,
                  textAlign: pw.TextAlign.center,
                  maxLines: 2,
                  style: const pw.TextStyle(fontSize: 7),
                ),
              ),
          ],
        ),
      ],
    );
  }

  String _formatDistance(double? meters) {
    if (meters == null) return '-';
    return '${(meters / 1000).toStringAsFixed(1)} KM';
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '-';
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final local = date.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  String _formatTripDuration(DateTime? start, DateTime? end) {
    if (start == null || end == null || end.isBefore(start)) return '-';
    final duration = end.difference(start);
    if (duration.inHours >= 24) {
      final days = duration.inDays;
      return '${days}D ${days}N';
    }
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    if (hours == 0) return '$minutes menit';
    if (minutes == 0) return '$hours jam';
    return '$hours jam $minutes menit';
  }
}
