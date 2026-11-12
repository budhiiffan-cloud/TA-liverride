enum TouringNextAction {
  join,
  checklist,
  route,
  participants,
  readiness,
  start,
  travel,
  wait,
  none,
}

/// Presentation policy; database checks are repeated before changing status.
TouringNextAction touringNextAction({
  required String status,
  required String? role,
  required String? participation,
  required bool readOnly,
  required bool routeReady,
  required bool uniqueLeader,
  required bool allReady,
  required bool ownReady,
}) {
  if (readOnly) return TouringNextAction.none;
  if (status == 'RUNNING') {
    return participation == 'confirmed'
        ? TouringNextAction.travel
        : TouringNextAction.none;
  }
  if (status != 'OPEN') return TouringNextAction.none;
  if (participation == null || participation == 'cancelled') {
    return TouringNextAction.join;
  }
  if (role == 'ketua') {
    if (!routeReady) return TouringNextAction.route;
    if (!uniqueLeader) return TouringNextAction.participants;
    if (!allReady) return TouringNextAction.readiness;
    return TouringNextAction.start;
  }
  if (participation == 'waiting_list') return TouringNextAction.wait;
  if (participation == 'confirmed' && !ownReady) {
    return TouringNextAction.checklist;
  }
  return TouringNextAction.wait;
}

bool touringRouteReady(List<Map<String, dynamic>> checkpoints) =>
    checkpoints.length >= 2 &&
    checkpoints.every((point) {
      final lat = point['latitude'];
      final lon = point['longitude'];
      return lat is num &&
          lon is num &&
          lat.isFinite &&
          lon.isFinite &&
          lat.abs() <= 90 &&
          lon.abs() <= 180;
    });

class TouringReadiness {
  const TouringReadiness({
    required this.requirements,
    required this.approvedByUser,
  });
  final int requirements;
  final Map<String, int> approvedByUser;
  int get total => requirements * approvedByUser.length;
  int get approved =>
      approvedByUser.values.fold(0, (sum, count) => sum + count);
  bool readyFor(String userId) => (approvedByUser[userId] ?? 0) >= requirements;
}
