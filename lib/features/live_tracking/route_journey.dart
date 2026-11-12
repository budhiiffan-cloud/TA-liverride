import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

class RouteProgress {
  const RouteProgress(this.segment, this.fraction, this.position, this.meters);
  final int segment;
  final double fraction;
  final LatLng position;
  final double meters;
  int get index => fraction >= 0.999999 ? segment + 1 : segment;
}

enum RouteTravelStatus {
  unavailable('Lokasi belum tersedia'),
  onRoute('Di jalur'),
  offRoute('Di luar rute'),
  matching('Mencocokkan ulang');

  const RouteTravelStatus(this.label);
  final String label;
}

class RouteRange {
  const RouteRange(this.start, this.end);
  final double start;
  final double end;
}

class RouteStage extends RouteRange {
  const RouteStage(super.start, super.end, this.firstSegment, this.lastSegment);
  final int firstSegment;
  final int lastSegment;
}

/// Immutable, computed once per route, not an overlap scan per GPS sample.
class RouteGeometry {
  RouteGeometry(List<LatLng> points) : route = List.unmodifiable(points) {
    final lengths = <double>[0];
    for (var i = 1; i < route.length; i++) {
      lengths.add(
        lengths.last +
            Geolocator.distanceBetween(
              route[i - 1].latitude,
              route[i - 1].longitude,
              route[i].latitude,
              route[i].longitude,
            ),
      );
    }
    cumulative = List.unmodifiable(lengths);
    final visits = <RouteStage>[];
    final ids = List<int>.filled(math.max(0, route.length - 1), 0);
    final seenEdges = <String>{};
    int? previous;
    var first = 0;
    var lookBack = 0;
    var previousRetraced = false;
    String key(LatLng p) =>
        '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
    for (var i = 0; i < ids.length; i++) {
      if (cumulative[i + 1] - cumulative[i] < 0.01) {
        ids[i] = visits.length;
        continue;
      }
      final a = route[i];
      final b = route[i + 1];
      final retraced = seenEdges.contains('${key(b)}:${key(a)}');
      var reverseTurn = false;
      if (previous != null) {
        final p = route[previous];
        final q = route[previous + 1];
        final cosLat = math.cos(a.latitude * math.pi / 180);
        final x1 = (q.longitude - p.longitude) * cosLat;
        final y1 = q.latitude - p.latitude;
        final x2 = (b.longitude - a.longitude) * cosLat;
        final y2 = b.latitude - a.latitude;
        reverseTurn =
            (x1 * x2 + y1 * y2) /
                math.sqrt((x1 * x1 + y1 * y1) * (x2 * x2 + y2 * y2)) <
            -0.5;
        // A U-turn may consist of many small bends or two right angles.
        // A rolling 200 m approach is computed with a monotonic pointer: O(n).
        final target = math.max(cumulative[first], cumulative[i] - 200);
        if (lookBack < first) lookBack = first;
        while (lookBack + 1 < i && cumulative[lookBack + 1] <= target) {
          lookBack++;
        }
        final span = cumulative[lookBack + 1] - cumulative[lookBack];
        final t = span == 0
            ? 0.0
            : ((target - cumulative[lookBack]) / span).clamp(0.0, 1.0);
        final ref = LatLng(
          route[lookBack].latitude +
              t * (route[lookBack + 1].latitude - route[lookBack].latitude),
          route[lookBack].longitude +
              t * (route[lookBack + 1].longitude - route[lookBack].longitude),
        );
        final approachX = (a.longitude - ref.longitude) * cosLat;
        final approachY = a.latitude - ref.latitude;
        final denominator = math.sqrt(
          (approachX * approachX + approachY * approachY) * (x2 * x2 + y2 * y2),
        );
        if (denominator > 0) {
          reverseTurn =
              reverseTurn ||
              (approachX * x2 + approachY * y2) / denominator < -0.5;
        }
      }
      if (previous != null &&
          (reverseTurn || (retraced && !previousRetraced))) {
        visits.add(RouteStage(cumulative[first], cumulative[i], first, i - 1));
        first = i;
      }
      ids[i] = visits.length;
      seenEdges.add('${key(a)}:${key(b)}');
      previousRetraced = retraced;
      previous = i;
    }
    if (ids.isNotEmpty && cumulative.last > 0) {
      visits.add(
        RouteStage(cumulative[first], cumulative.last, first, ids.length - 1),
      );
    }
    stages = List.unmodifiable(visits);
    segmentStages = List.unmodifiable(ids);
  }
  final List<LatLng> route;
  late final List<double> cumulative;
  late final List<RouteStage> stages;
  late final List<int> segmentStages;
  double get length => cumulative.last;
  int stageOf(RouteProgress progress) => segmentStages[progress.segment];

  RouteProgress at(double meters) {
    final target = meters.clamp(0.0, length);
    for (var i = 0; i < route.length - 1; i++) {
      final distance = cumulative[i + 1] - cumulative[i];
      if (distance > 0 &&
          (target <= cumulative[i + 1] || i == route.length - 2)) {
        final t = ((target - cumulative[i]) / distance).clamp(0.0, 1.0);
        return RouteProgress(
          i,
          t,
          t == 0
              ? route[i]
              : t == 1
              ? route[i + 1]
              : LatLng(
                  route[i].latitude +
                      t * (route[i + 1].latitude - route[i].latitude),
                  route[i].longitude +
                      t * (route[i + 1].longitude - route[i].longitude),
                ),
          target,
        );
      }
    }
    return RouteProgress(0, 0, route.first, 0);
  }

  List<LatLng> slice(double start, double end) {
    if (route.length < 2 || end - start < 0.01 || length == 0) return const [];
    return [
      at(start).position,
      for (var i = 1; i < route.length - 1; i++)
        if (cumulative[i] > start && cumulative[i] < end) route[i],
      at(end).position,
    ];
  }
}

class RouteJourney {
  const RouteJourney({
    required this.geometry,
    required this.progress,
    required this.confirmed,
    required this.status,
    required this.ambiguous,
  });
  final RouteGeometry geometry;
  final RouteProgress? progress;
  final List<RouteRange> confirmed;
  final RouteTravelStatus status;
  final bool ambiguous;
  int? get activeStage => progress == null ? null : geometry.stageOf(progress!);
}
