import 'package:geolocator/geolocator.dart';

class GeofencePosition {
  const GeofencePosition(this.latitude, this.longitude, this.recordedAt);

  final double latitude;
  final double longitude;
  final DateTime recordedAt;

  bool isFresh(DateTime now) {
    final age = now.difference(recordedAt);
    return age >= const Duration(seconds: -5) &&
        age <= MovingGeofenceMonitor.maximumPositionAge &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude.abs() <= 90 &&
        longitude.abs() <= 180;
  }
}

class GeofenceEvent {
  const GeofenceEvent({
    required this.userId,
    required this.distanceMeters,
    required this.outside,
  });

  final String userId;
  final double distanceMeters;
  final bool outside;
}

/// Memantau jarak langsung terhadap Leader, bukan progres checkpoint/rute.
class MovingGeofenceMonitor {
  static const radiusMeters = 1000.0;
  static const reentryRadiusMeters = 950.0;
  static const outsideDuration = Duration(seconds: 30);
  static const maximumPositionAge = Duration(seconds: 45);

  final Map<String, DateTime> _outsideSince = {};
  final Map<String, double> _active = {};
  String? _leaderId;
  DateTime? _lastEvaluation;

  Map<String, double> get activeAlerts => Map.unmodifiable(_active);

  void pause() {
    _outsideSince.clear();
    _lastEvaluation = null;
  }

  List<GeofenceEvent> evaluate({
    required DateTime now,
    required String leaderId,
    required Set<String> participantIds,
    required Map<String, GeofencePosition> positions,
  }) {
    if (_leaderId != leaderId) {
      _outsideSince.clear();
      _active.clear();
      _leaderId = leaderId;
    }
    final previousEvaluation = _lastEvaluation;
    if (previousEvaluation != null &&
        (now.isBefore(previousEvaluation) ||
            now.difference(previousEvaluation) > const Duration(seconds: 10))) {
      // Waktu saat monitoring terhenti tidak dihitung sebagai 30 detik bukti.
      _outsideSince.clear();
    }
    _lastEvaluation = now;
    _outsideSince.removeWhere((id, _) => !participantIds.contains(id));
    _active.removeWhere(
      (id, _) => !participantIds.contains(id) || id == leaderId,
    );
    final leader = positions[leaderId];
    if (leader == null || !leader.isFresh(now)) {
      _outsideSince.clear();
      return const [];
    }

    final events = <GeofenceEvent>[];
    for (final id in participantIds) {
      if (id == leaderId) continue;
      final position = positions[id];
      if (position == null || !position.isFresh(now)) {
        _outsideSince.remove(id);
        continue;
      }
      final distance = Geolocator.distanceBetween(
        leader.latitude,
        leader.longitude,
        position.latitude,
        position.longitude,
      );
      if (_active.containsKey(id)) {
        if (distance <= reentryRadiusMeters) {
          _active.remove(id);
          _outsideSince.remove(id);
          events.add(
            GeofenceEvent(userId: id, distanceMeters: distance, outside: false),
          );
        } else {
          _active[id] = distance;
        }
      } else if (distance > radiusMeters) {
        final since = _outsideSince.putIfAbsent(id, () => now);
        if (now.difference(since) >= outsideDuration) {
          _active[id] = distance;
          _outsideSince.remove(id);
          events.add(
            GeofenceEvent(userId: id, distanceMeters: distance, outside: true),
          );
        }
      } else {
        _outsideSince.remove(id);
      }
    }
    return events;
  }
}
