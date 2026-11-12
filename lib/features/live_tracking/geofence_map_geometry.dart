import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'moving_geofence_monitor.dart';

/// Uses the same leader identity and freshness rules as the alert monitor.
LatLng? geofenceLeaderCenter(
  Map<String, Map<String, dynamic>> participants,
  Map<String, GeofencePosition> positions,
  DateTime now,
) {
  final leaders = participants.entries.where(
    (entry) => entry.value['is_leader'] == true,
  );
  if (leaders.length != 1) return null;
  final position = positions[leaders.single.key];
  if (position == null || !position.isFresh(now)) return null;
  return LatLng(position.latitude, position.longitude);
}

/// A geographic polygon: its radius stays in meters at every map zoom.
Map<String, dynamic> geofenceAreaGeoJson(LatLng? center) {
  final features = <Map<String, dynamic>>[];
  if (center != null &&
      center.latitude.isFinite &&
      center.longitude.isFinite &&
      center.latitude.abs() <= 90 &&
      center.longitude.abs() <= 180) {
    final latitude = center.latitude * math.pi / 180;
    final longitude = center.longitude * math.pi / 180;
    final ring = <List<double>>[];
    for (var i = 0; i < 64; i++) {
      final bearing = i * 2 * math.pi / 64;
      var angle = MovingGeofenceMonitor.radiusMeters / 6371008.8;
      LatLng destination() {
        final lat = math.asin(
          (math.sin(latitude) * math.cos(angle) +
                  math.cos(latitude) * math.sin(angle) * math.cos(bearing))
              .clamp(-1.0, 1.0),
        );
        final lon =
            longitude +
            math.atan2(
              math.sin(bearing) * math.sin(angle) * math.cos(latitude),
              math.cos(angle) - math.sin(latitude) * math.sin(lat),
            );
        return LatLng(
          lat * 180 / math.pi,
          (lon * 180 / math.pi + 540) % 360 - 180,
        );
      }

      var point = destination();
      // Calibrate to the monitor's own distance metric, rather than a circle
      // in screen pixels or a radius that varies with latitude/projection.
      final measured = Geolocator.distanceBetween(
        center.latitude,
        center.longitude,
        point.latitude,
        point.longitude,
      );
      angle *= MovingGeofenceMonitor.radiusMeters / measured;
      point = destination();
      ring.add([point.longitude, point.latitude]);
    }
    ring.add(List<double>.of(ring.first));
    features.add({
      'type': 'Feature',
      'properties': {'radius_m': MovingGeofenceMonitor.radiusMeters},
      'geometry': {
        'type': 'Polygon',
        'coordinates': [ring],
      },
    });
  }
  return {'type': 'FeatureCollection', 'features': features};
}
