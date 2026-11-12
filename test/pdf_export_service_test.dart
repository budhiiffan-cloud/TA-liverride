import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:liverride/features/history_stats/pdf_export_service.dart';

void main() {
  test('membuat poster PDF dengan foto dan checkpoint', () async {
    final photo = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final bytes = await const PdfExportService().generateTouringPoster(
      TouringPdfData(
        startPoint: 'Jakarta',
        destination: 'Bandung',
        distanceMeters: 153200,
        startedAt: DateTime.utc(2026, 3, 23, 8),
        completedAt: DateTime.utc(2026, 3, 23, 12, 30),
        photos: [photo, photo, photo, photo],
        checkpointNames: const ['Start', 'Istirahat', 'Finish'],
        routeMapImage: photo,
      ),
    );

    expect(bytes, isNotEmpty);
    expect(ascii.decode(bytes.take(4).toList()), '%PDF');
  });

  test('empat foto, nama panjang, dan peta tetap dapat diekspor', () async {
    final fixtureDir = Platform.environment['PDF_AUDIT_FIXTURES'];
    final placeholder = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final photos = fixtureDir == null
        ? List.generate(4, (_) => placeholder)
        : await Future.wait(
            List.generate(
              4,
              (i) => File('$fixtureDir/photo-${i + 1}.png').readAsBytes(),
            ),
          );
    final map = fixtureDir == null
        ? placeholder
        : await File('$fixtureDir/route.png').readAsBytes();
    final bytes = await const PdfExportService().generateTouringPoster(
      TouringPdfData(
        startPoint:
            'Touring Jelajah Nusantara Bersama Komunitas Liverride '
            'dari Jakarta melalui Puncak dan Perkebunan Teh Cianjur',
        destination:
            'Bandung, Lembang, dan Kawasan Wisata Pegunungan '
            'Jawa Barat untuk Perjalanan Kebersamaan Akhir Pekan',
        distanceMeters: 153200,
        startedAt: DateTime.utc(2026, 10, 23, 1),
        completedAt: DateTime.utc(2026, 10, 23, 5, 30),
        photos: photos,
        checkpointNames: const ['Start Jakarta', 'Puncak', 'Finish Bandung'],
        routeMapImage: map,
      ),
    );
    expect(ascii.decode(bytes.take(4).toList()), '%PDF');
    final output = Platform.environment['PDF_AUDIT_OUTPUT'];
    if (output != null) {
      final file = File(output);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }
  });

  test(
    'checkpoint kosong dan waktu selesai null tetap dapat diekspor',
    () async {
      final photo = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final bytes = await const PdfExportService().generateTouringPoster(
        TouringPdfData(
          startPoint: 'Jakarta',
          destination: 'Bandung',
          distanceMeters: null,
          startedAt: null,
          completedAt: null,
          photos: [photo],
          checkpointNames: const [],
        ),
      );
      expect(ascii.decode(bytes.take(4).toList()), '%PDF');
    },
  );
}
