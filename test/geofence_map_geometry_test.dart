import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/geofence_map_geometry.dart';
import 'package:liverride/features/live_tracking/moving_geofence_monitor.dart';

void main() {
  test('area is a closed 1000m geographic ring at different latitudes', () {
    for (final center in [const LatLng(-7.8, 112), const LatLng(60, 10)]) {
      final data = geofenceAreaGeoJson(center);
      final feature = (data['features'] as List).single;
      final ring = (feature['geometry']['coordinates'] as List).single as List;
      expect(ring.length, 65);
      expect(ring.first, ring.last);
      for (final point in ring) {
        expect(
          Geolocator.distanceBetween(
            center.latitude,
            center.longitude,
            point[1] as double,
            point[0] as double,
          ),
          closeTo(1000, 0.1),
        );
      }
    }
    expect(geofenceAreaGeoJson(null)['features'], isEmpty);
    expect(
      geofenceAreaGeoJson(const LatLng(double.nan, 0))['features'],
      isEmpty,
    );
  });

  test('only the unique fresh leader defines the moving area', () {
    final now = DateTime.utc(2026, 10, 30);
    final participants = <String, Map<String, dynamic>>{
      'leader': {'is_leader': true},
      'member': {'is_leader': false},
    };
    final positions = {
      'leader': GeofencePosition(-7.8, 112, now),
      'member': GeofencePosition(-8, 113, now),
    };
    expect(
      geofenceLeaderCenter(participants, positions, now),
      const LatLng(-7.8, 112),
    );
    positions['leader'] = GeofencePosition(-7.9, 112.1, now);
    expect(
      geofenceLeaderCenter(participants, positions, now),
      const LatLng(-7.9, 112.1),
    );
    expect(
      geofenceLeaderCenter(
        participants,
        positions,
        now.add(const Duration(seconds: 46)),
      ),
      isNull,
    );
    positions.remove('leader');
    expect(geofenceLeaderCenter(participants, positions, now), isNull);
    positions['leader'] = GeofencePosition(-7.8, 112, now);
    participants['member']!['is_leader'] = true;
    expect(geofenceLeaderCenter(participants, positions, now), isNull);
    participants.clear();
    expect(geofenceLeaderCenter(participants, positions, now), isNull);
  });
}
