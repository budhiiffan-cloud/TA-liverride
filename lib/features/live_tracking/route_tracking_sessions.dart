import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'route_progress_matcher.dart';

/// In-memory observations only. No fabricated history after a process restart.
class RouteTrackingSessions {
  static final instance = RouteTrackingSessions();
  final _sessions = <(String, String), RouteProgressMatcher>{};
  final _startedAt = <(String, String), DateTime?>{};

  RouteProgressMatcher open(
    String userId,
    String touringId,
    List<LatLng> route, {
    DateTime Function()? clock,
    DateTime? startedAt,
  }) {
    final key = (userId, touringId);
    final previous = _sessions[key];
    if (previous != null &&
        _startedAt[key] == startedAt?.toUtc() &&
        previous.route.length == route.length &&
        Iterable<int>.generate(route.length)
            .every((i) => previous.route[i] == route[i])) {
      if (kDebugMode) debugPrint('route_session source=reused');
      return previous;
    }
    _startedAt[key] = startedAt?.toUtc();
    if (kDebugMode) {
      debugPrint(
        'route_session source=new reason=${previous == null ? 'first_open' : 'run_or_geometry_changed'}',
      );
    }
    return _sessions[key] = RouteProgressMatcher(route, clock: clock);
  }

  void retainUser(String? userId) {
    _sessions.removeWhere((key, _) => key.$1 != userId);
    _startedAt.removeWhere((key, _) => key.$1 != userId);
  }

  void endTouring(String touringId) {
    _sessions.removeWhere((key, _) => key.$2 == touringId);
    _startedAt.removeWhere((key, _) => key.$2 == touringId);
  }
}
