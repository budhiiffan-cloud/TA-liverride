import 'moving_geofence_monitor.dart';

class PositionState {
  static GeofencePosition? parse(Map<String, dynamic> row) {
    final lat = row['latitude'];
    final lng = row['longitude'];
    final at = DateTime.tryParse(row['updated_at']?.toString() ?? '');
    if (lat is! num ||
        lng is! num ||
        at == null ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat.abs() > 90 ||
        lng.abs() > 180) {
      return null;
    }
    return GeofencePosition(lat.toDouble(), lng.toDouble(), at.toUtc());
  }

  static bool fresh(Map<String, dynamic> row, DateTime now) =>
      parse(row)?.isFresh(now) ?? false;
  static void merge(
    Map<String, Map<String, dynamic>> target,
    Iterable<Map<String, dynamic>> rows,
  ) {
    for (final row in rows) {
      final id = row['user_id']?.toString();
      final sample = parse(row);
      if (id == null ||
          sample == null ||
          sample.recordedAt.isAfter(
            DateTime.now().toUtc().add(const Duration(seconds: 5)),
          )) {
        continue;
      }
      final old = target[id];
      final previous = old == null ? null : parse(old);
      if (previous == null || sample.recordedAt.isAfter(previous.recordedAt)) {
        target[id] = Map<String, dynamic>.from(row);
      }
    }
  }
}
