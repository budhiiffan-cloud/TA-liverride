import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../live_tracking/route_journey.dart';

/// Ordered visits are sliced by along-route distance, never by coordinate sets.
class RouteJourneyPresentation {
  const RouteJourneyPresentation(this.journey);
  final RouteJourney journey;
  List<LineOptions> get lines {
    final geometry = journey.geometry;
    final progress = journey.progress;
    if (progress == null) {
      // The planned route is useful before GPS can establish progress too.
      // Rendering it must not invent a matched position or traveled history.
      return geometry.route.length < 2
          ? const []
          : [
              LineOptions(
                geometry: geometry.route,
                lineColor: '#FFFFFF',
                lineWidth: 6,
                lineOpacity: 1,
              ),
              LineOptions(
                geometry: geometry.route,
                lineColor: '#1565C0',
                lineWidth: 4,
                lineOpacity: 1,
              ),
            ];
    }
    final result = <LineOptions>[];
    final active = journey.activeStage!;
    // Later visits are hollow rails: they cannot paint over the gray center.
    for (var i = active + 1; i < geometry.stages.length; i++) {
      final stage = geometry.stages[i];
      result.add(
        LineOptions(
          geometry: geometry.slice(stage.start, stage.end),
          lineColor: '#8E7DBE',
          lineWidth: 1.5,
          lineGapWidth: 10,
          lineOpacity: 0.65,
        ),
      );
    }
    // Unobserved past (initial prefix, GPS gaps, alternative roads) stays neutral.
    var cursor = 0.0;
    for (final range in journey.confirmed) {
      final end = math.min(range.start, progress.meters);
      if (end > cursor) {
        result.add(
          LineOptions(
            geometry: geometry.slice(cursor, end),
            lineColor: '#C79B52',
            lineWidth: 8,
            lineOpacity: 0.7,
          ),
        );
      }
      cursor = math.max(cursor, math.min(range.end, progress.meters));
    }
    if (cursor < progress.meters) {
      result.add(
        LineOptions(
          geometry: geometry.slice(cursor, progress.meters),
          lineColor: '#C79B52',
          lineWidth: 8,
          lineOpacity: 0.7,
        ),
      );
    }
    for (final range in journey.confirmed) {
      if (range.start >= progress.meters) continue;
      result.add(
        LineOptions(
          geometry: geometry.slice(
            range.start,
            math.min(range.end, progress.meters),
          ),
          lineColor: '#B0B7BF',
          lineWidth: 8,
          lineOpacity: 1,
        ),
      );
    }
    if (active > 0) {
      // The active visit's unknown gap must remain visible even when an older
      // visit on the same road has already been confirmed underneath it.
      void center(double start, double end, String color) {
        final points = geometry.slice(start, end);
        if (points.length < 2) return;
        result.add(
          LineOptions(
            geometry: points,
            lineColor: '#FFFFFF',
            lineWidth: 6,
            lineOpacity: 1,
          ),
        );
        result.add(
          LineOptions(
            geometry: points,
            lineColor: color,
            lineWidth: 4,
            lineOpacity: 1,
          ),
        );
      }

      var at = geometry.stages[active].start;
      for (final range in journey.confirmed) {
        if (range.end <= at || range.start >= progress.meters) continue;
        final start = math.max(at, range.start);
        center(at, math.min(start, progress.meters), '#C79B52');
        final end = math.min(range.end, progress.meters);
        center(start, end, '#B0B7BF');
        at = end;
      }
      center(at, progress.meters, '#C79B52');
    }
    final end = geometry.stages[active].end;
    if (end > progress.meters + 0.01) {
      final remaining = geometry.slice(progress.meters, end);
      // Blue active visit is narrower, leaving gray history/outer future rails
      // visible when the same road is used again. No displaced road geometry.
      result.add(
        LineOptions(
          geometry: remaining,
          lineColor: '#FFFFFF',
          lineWidth: 6,
          lineOpacity: 1,
        ),
      );
      result.add(
        LineOptions(
          geometry: remaining,
          lineColor: '#1565C0',
          lineWidth: 4,
          lineOpacity: 1,
        ),
      );
    }
    return result.where((line) => (line.geometry?.length ?? 0) > 1).toList();
  }

  ({LatLng position, double bearing})? get direction {
    if (journey.progress == null ||
        journey.ambiguous ||
        journey.status != RouteTravelStatus.onRoute) {
      return null;
    }
    final g = journey.geometry;
    final stage = g.stages[journey.activeStage!];
    final at = math.min(journey.progress!.meters + 25, stage.end - 0.1);
    if (at < stage.start || stage.end - stage.start < 0.2) return null;
    final a = g.at(at).position;
    final b = g.at(math.min(at + 5, stage.end)).position;
    final bearing = Geolocator.bearingBetween(
      a.latitude,
      a.longitude,
      b.latitude,
      b.longitude,
    );
    return (position: a, bearing: (bearing + 360) % 360);
  }
}

class RouteJourneyPanel extends StatelessWidget {
  const RouteJourneyPanel({super.key, required this.journey});
  final RouteJourney journey;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final stage = journey.activeStage;
    final icon = switch (journey.status) {
      RouteTravelStatus.onRoute => Icons.route,
      RouteTravelStatus.offRoute => Icons.wrong_location_outlined,
      RouteTravelStatus.matching => Icons.sync,
      RouteTravelStatus.unavailable => Icons.location_disabled_outlined,
    };
    return Material(
      color: colors.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: journey.status == RouteTravelStatus.offRoute
                      ? colors.error
                      : colors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    journey.status.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (stage != null)
                  Text('Tahap ${stage + 1}/${journey.geometry.stages.length}'),
                IconButton(
                  tooltip: 'Arti garis dan pengamatan',
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => const _RouteLegend(),
                  ),
                  icon: const Icon(Icons.info_outline, size: 20),
                ),
              ],
            ),
            if (journey.ambiguous)
              const Text(
                'Tahap belum pasti; progres ditahan.',
                style: TextStyle(fontSize: 12),
              ),
            const Text(
              'Riwayat hanya selama aplikasi ini terbuka.',
              style: TextStyle(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteLegend extends StatelessWidget {
  const _RouteLegend();
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Garis perjalanan'),
    content: const Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _LegendLine(Color(0xFFC79B52), 8, 'Cokelat: belum terpantau'),
        _LegendLine(
          Color(0xFFB0B7BF),
          8,
          'Abu-abu tebal: terkonfirmasi dilalui',
        ),
        _LegendLine(
          Color(0xFF1565C0),
          4,
          'Biru: rute rencana / sisa tahap aktif',
        ),
        _LegendLine(
          Color(0xFF8E7DBE),
          2,
          'Rel ungu: tahap berikutnya',
          rails: true,
        ),
        SizedBox(height: 12),
        Text(
          'Sebelum posisi cocok dengan rute, garis biru menunjukkan rute rencana. '
          'Panah petunjuk muncul setelah posisi di jalur terkonfirmasi.',
        ),
        SizedBox(height: 8),
        Text(
          'Riwayat dimulai dari sampel GPS sesi aplikasi ini. Bagian sebelum mulai, '
          'jeda GPS, dan jalan alternatif tidak dianggap sudah dilalui. '
          'Riwayat tidak disimpan setelah aplikasi dimulai ulang.',
        ),
        SizedBox(height: 8),
        Text(
          'Pada ruas bertumpuk, garis tengah menunjukkan tahap aktif; '
          'tepian menunjukkan riwayat dan tahap berikutnya.',
        ),
        SizedBox(height: 8),
        Text('Status rute terpisah dari geofencing jarak terhadap Leader.'),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Tutup'),
      ),
    ],
  );
}

class _LegendLine extends StatelessWidget {
  const _LegendLine(this.color, this.width, this.text, {this.rails = false});
  final Color color;
  final double width;
  final String text;
  final bool rails;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(
          width: 30,
          height: 12,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(height: width, color: color),
              if (rails) ...[
                const SizedBox(height: 5),
                Container(height: width, color: color),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );
}
