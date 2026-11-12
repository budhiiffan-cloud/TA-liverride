import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'route_journey.dart';
export 'route_journey.dart';

class _Candidate {
  const _Candidate(this.progress, this.separation);
  final RouteProgress progress;
  final double separation;
}

class RouteProgressMatcher {
  RouteProgressMatcher(List<LatLng> route, {DateTime Function()? clock})
    : route = List.unmodifiable(route),
      _clock = clock ?? DateTime.now {
    geometry = RouteGeometry(this.route);
    cumulative = geometry.cumulative;
  }
  final List<LatLng> route;
  late final RouteGeometry geometry;
  late final List<double> cumulative;
  final List<RouteRange> _confirmed = [];
  String _decision = 'initial';
  String? _probeResetReason;
  double? _candidateSeparation;
  double? _candidateMeters;
  RouteJourney? _journey;
  RouteTravelStatus status = RouteTravelStatus.unavailable;
  bool ambiguous = false;
  bool _needsReacquisition = false;
  DateTime? _lastValidTime;
  DateTime? _farSince;
  int _farCount = 0;
  RouteProgress? _observation;
  LatLng? _observationPoint;
  DateTime? _observationTime;
  final List<({LatLng point, DateTime time, List<_Candidate> candidates})>
  _initialFixes = [];
  final List<({LatLng point, DateTime time, _Candidate candidate})> _proofs =
      [];

  RouteJourney get journey => _journey ??= RouteJourney(
    geometry: geometry,
    progress: progress,
    confirmed: List.unmodifiable(_confirmed),
    status: status,
    ambiguous: ambiguous,
  );

  void _setStatus(RouteTravelStatus value, {bool uncertain = false}) {
    if (status != value || ambiguous != uncertain) {
      status = value;
      ambiguous = uncertain;
      _journey = null;
    }
  }

  /// Called by the page timer too, so silent GPS loss cannot look on-route.
  void refreshAvailability() {
    if (_lastValidTime == null ||
        _clock().difference(_lastValidTime!) > const Duration(seconds: 45)) {
      markUnavailable();
    }
  }

  void markUnavailable() {
    _decision = 'location_unavailable';
    _setStatus(RouteTravelStatus.unavailable);
    _needsReacquisition = progress != null;
    _farSince = null;
    _farCount = 0;
    _breakObservation();
    _clearProbe();
    _initialFixes.clear();
  }

  void _breakObservation() {
    _observation = null;
    _observationPoint = null;
    _observationTime = null;
  }

  void _observe(_Candidate fix, LatLng point, DateTime time) {
    final previous = _observation;
    final seconds = _observationTime == null
        ? 0.0
        : time.difference(_observationTime!).inMilliseconds / 1000;
    if (fix.separation <= 25 &&
        previous != null &&
        seconds > 0 &&
        seconds <= 15 &&
        fix.progress.meters >= previous.meters &&
        // 35 m/s (126 km/h), plus projection tolerance. The separate
        // displacement check prevents a stationary GPS fix painting a bend.
        fix.progress.meters - previous.meters <= 25 + 35 * seconds &&
        fix.progress.meters - previous.meters <=
            25 + distance(_observationPoint!, point) * 1.8) {
      _confirm(previous.meters, fix.progress.meters);
    }
    if (fix.separation > 25) {
      _breakObservation();
    } else {
      _observation = fix.progress;
      _observationPoint = point;
      _observationTime = time;
    }
  }

  void _confirm(double start, double end) {
    if (end - start < 0.01) return;
    final intervals = [..._confirmed, RouteRange(start, end)]
      ..sort((a, b) => a.start.compareTo(b.start));
    final merged = <RouteRange>[];
    for (final range in intervals) {
      if (merged.isNotEmpty && range.start <= merged.last.end + 0.001) {
        final old = merged.removeLast();
        merged.add(RouteRange(old.start, math.max(old.end, range.end)));
      } else {
        merged.add(range);
      }
    }
    if (merged.length == _confirmed.length &&
        Iterable<int>.generate(merged.length).every(
          (i) =>
              merged[i].start == _confirmed[i].start &&
              merged[i].end == _confirmed[i].end,
        )) {
      return;
    }
    _confirmed
      ..clear()
      ..addAll(merged);
    _journey = null;
  }

  bool _isAmbiguous(List<_Candidate> candidates, _Candidate best) =>
      candidates.any(
        (c) =>
            c.separation <= best.separation + 15 &&
            (c.progress.meters - best.progress.meters).abs() > 60,
      );

  void _assessDistance(List<_Candidate> candidates, DateTime time) {
    final current = progress;
    var separation = candidates.isEmpty
        ? double.infinity
        : candidates.first.separation;
    if (current != null) {
      separation = double.infinity;
      // A nearby, unrelated future/parallel branch cannot claim we are on-route.
      final stage = geometry.stageOf(current);
      final center = _observedReverse && _lastLocalMeters != null
          ? _lastLocalMeters!
          : current.meters;
      for (final c in candidates.where(
        (c) => geometry.stageOf(c.progress) == stage,
      )) {
        final clamped = c.progress.meters.clamp(center - 120, center + 120);
        final along = c.progress.meters - clamped;
        separation = math.min(
          separation,
          math.sqrt(c.separation * c.separation + along * along),
        );
      }
    }
    if (separation > 60) {
      _breakObservation();
      _farSince ??= time;
      _farCount++;
      if (_farCount >= 3 &&
          time.difference(_farSince!) >= const Duration(seconds: 4)) {
        _needsReacquisition = true;
        _setStatus(RouteTravelStatus.offRoute);
      }
    } else if (separation <= 35) {
      _farSince = null;
      _farCount = 0;
    } else {
      // Dead band breaks evidence, not the currently displayed status.
      _farSince = null;
      _farCount = 0;
      _breakObservation();
    }
  }

  bool _gather(_Candidate candidate, LatLng point, DateTime time) {
    _candidateSeparation = candidate.separation;
    _candidateMeters = candidate.progress.meters;
    if (_probe != null) {
      final seconds = time.difference(_probeTime!).inMilliseconds / 1000;
      final along = candidate.progress.meters - _probe!.progress.meters;
      final displacement = distance(_probePoint!, point);
      if (seconds <= 0 ||
          seconds > 30 ||
          displacement > 30 + 60 * seconds ||
          along < -10 ||
          along > 25 + displacement * 1.8 ||
          geometry.stageOf(candidate.progress) !=
              geometry.stageOf(_probe!.progress)) {
        _clearProbe(
          reason: seconds <= 0
              ? 'non_increasing_time'
              : seconds > 30
              ? 'sample_gap'
              : geometry.stageOf(candidate.progress) !=
                    geometry.stageOf(_probe!.progress)
              ? 'stage_changed'
              : along < -10
              ? 'reverse_candidate'
              : 'implausible_candidate_motion',
        );
      }
    }
    if (_probe == null) {
      _probeStart = candidate;
      _probeStartPoint = point;
      _probeStartTime = time;
    }
    _probe = candidate;
    _probePoint = point;
    _probeTime = time;
    _evidence++;
    _proofs.add((point: point, time: time, candidate: candidate));
    // Bound memory during prolonged stationary/ambiguous correction.
    if (_proofs.length > 12) _proofs.removeAt(0);
    final along = candidate.progress.meters - _probeStart!.progress.meters;
    final displacement = distance(_probeStartPoint!, point);
    return _evidence >= 3 &&
        time.difference(_probeStartTime!) >= const Duration(seconds: 4) &&
        along >= -10 &&
        along <= 10 + displacement * 1.8;
  }

  bool _advanceStage(List<_Candidate> candidates, LatLng point, DateTime time) {
    final stage = geometry.stageOf(progress!);
    if (stage + 1 >= geometry.stages.length ||
        progress!.meters < geometry.stages[stage].end - 8) {
      return false;
    }
    final next = candidates
        .where(
          (c) =>
              geometry.stageOf(c.progress) == stage + 1 &&
              c.separation <= 25 &&
              c.progress.meters > geometry.stages[stage].end + 8,
        )
        .firstOrNull;
    if (next == null) return false;
    _breakObservation();
    _setStatus(RouteTravelStatus.matching, uncertain: true);
    _decision = 'collecting_stage_evidence';
    if (_gather(next, point, time) &&
        next.progress.meters - _probeStart!.progress.meters >= 8 &&
        distance(_probeStartPoint!, point) >= 8) {
      _accept(next, point, time, evidence: List.of(_proofs));
    }
    return true;
  }

  void _acquire(List<_Candidate> candidates, LatLng point, DateTime time) {
    final nearest = candidates.first;
    if (!_isAmbiguous(candidates, nearest)) {
      _initialFixes.clear();
      _accept(nearest, point, time);
      return;
    }
    _setStatus(RouteTravelStatus.matching, uncertain: true);
    _decision = 'ambiguous_initial_match';
    if (_initialFixes.isNotEmpty &&
        time.difference(_initialFixes.last.time) >
            const Duration(seconds: 15)) {
      _initialFixes.clear();
    }
    _initialFixes.add((point: point, time: time, candidates: candidates));
    if (_initialFixes.length > 3) _initialFixes.removeAt(0);
    if (_initialFixes.length < 3 ||
        time.difference(_initialFixes.first.time) <
            const Duration(seconds: 4)) {
      return;
    }
    // Dense multi-visit overlap has insufficient information. Bound the
    // directional search and hold instead of doing a quadratic overlap scan.
    if (candidates.where((c) => c.separation <= 25).length > 32) return;
    final chains =
        <List<({LatLng point, DateTime time, _Candidate candidate})>>[];
    for (final candidate in candidates.where((c) => c.separation <= 25)) {
      var current = candidate;
      final chain = [(point: point, time: time, candidate: candidate)];
      var valid = true;
      for (var j = 1; j >= 0; j--) {
        final fix = _initialFixes[j];
        final nextFix = _initialFixes[j + 1];
        final moved = distance(fix.point, nextFix.point);
        final seconds = nextFix.time.difference(fix.time).inMilliseconds / 1000;
        final previous = fix.candidates
            .where(
              (c) =>
                  c.separation <= 25 &&
                  geometry.stageOf(c.progress) ==
                      geometry.stageOf(current.progress) &&
                  current.progress.meters - c.progress.meters >= 3 &&
                  current.progress.meters - c.progress.meters <=
                      25 + moved * 1.8,
            )
            .firstOrNull;
        if (previous == null || moved > 30 + 60 * seconds) {
          valid = false;
          break;
        }
        chain.insert(0, (
          point: fix.point,
          time: fix.time,
          candidate: previous,
        ));
        current = previous;
      }
      if (valid && candidate.progress.meters - current.progress.meters >= 8) {
        chains.add(chain);
      }
    }
    if (chains.isEmpty) return;
    final best = chains.first;
    if (chains.any(
      (c) =>
          (c.last.candidate.progress.meters -
                  best.last.candidate.progress.meters)
              .abs() >
          60,
    )) {
      return;
    }
    _accept(best.last.candidate, point, time, evidence: best);
    _initialFixes.clear();
  }

  final DateTime Function() _clock;
  RouteProgress? progress;
  LatLng? _anchor;
  DateTime? _time;
  DateTime? _seenTime;
  _Candidate? _probe;
  _Candidate? _probeStart;
  LatLng? _probePoint;
  LatLng? _probeStartPoint;
  DateTime? _probeTime;
  DateTime? _probeStartTime;
  int _evidence = 0;
  bool _observedReverse = false;
  double? _lastLocalMeters;
  int get index => progress?.index ?? 0;

  static double distance(LatLng a, LatLng b) => Geolocator.distanceBetween(
    a.latitude,
    a.longitude,
    b.latitude,
    b.longitude,
  );

  void reset({bool clearObservations = true}) {
    progress = null;
    if (clearObservations) _confirmed.clear();
    _journey = null;
    _lastValidTime = null;
    _needsReacquisition = false;
    _setStatus(RouteTravelStatus.unavailable);
    _initialFixes.clear();
    _breakObservation();
    _anchor = null;
    _time = null;
    _seenTime = null;
    _observedReverse = false;
    _lastLocalMeters = null;
    _clearProbe();
  }

  void _clearProbe({String reason = 'continuity_broken'}) {
    if (_evidence > 0) _probeResetReason = reason;
    _probe = _probeStart = null;
    _probePoint = _probeStartPoint = null;
    _probeTime = _probeStartTime = null;
    _evidence = 0;
    _proofs.clear();
  }

  /// Keeps the legacy vertex index for callers; [progress] is the precise result.
  /// Normal travel is monotonic. Reacquisition needs 3 samples over >=4 seconds.
  /// Backward correction additionally needs forward motion on the proposed route:
  /// actually riding backwards retains the last traveled boundary, also on
  /// returning forward below that boundary after an observed reversal.
  int update(LatLng point, DateTime? time, {double? accuracy}) {
    final previous = progress?.meters;
    final previousStatus = status;
    _decision = 'held';
    _probeResetReason = null;
    _candidateSeparation = _candidateMeters = null;
    final result = _update(point, time);
    if (kDebugMode) {
      double? endpointDistance(LatLng endpoint) {
        if (!point.latitude.isFinite || !point.longitude.isFinite) return null;
        final meters = distance(point, endpoint);
        return meters.isFinite ? meters : null;
      }

      debugPrint(
        'route_match ${jsonEncode({
          'time': time?.toUtc().toIso8601String(),
          'accuracy_m': accuracy?.isFinite == true ? accuracy : null,
          'start_distance_m': route.isEmpty ? null : endpointDistance(route.first),
          'end_distance_m': route.isEmpty ? null : endpointDistance(route.last),
          'separation_m': _candidateSeparation,
          'previous_m': previous,
          'candidate_m': _candidateMeters,
          'accepted_m': progress?.meters,
          'previous_status': previousStatus.name,
          'status': status.name,
          'reason': _decision,
          'ambiguous': ambiguous,
          'evidence': _evidence,
          'evidence_reset': _probeResetReason,
          'confirmed': _confirmed.map((r) => [r.start, r.end]).toList(),
        })}',
      );
    }
    return result;
  }

  int _update(LatLng point, DateTime? time) {
    final now = _clock().toUtc();
    if (route.length < 2 ||
        time == null ||
        !point.latitude.isFinite ||
        !point.longitude.isFinite ||
        point.latitude.abs() > 90 ||
        point.longitude.abs() > 180 ||
        now.difference(time) > const Duration(seconds: 45) ||
        time.difference(now) > const Duration(seconds: 5) ||
        (_seenTime != null && !time.isAfter(_seenTime!))) {
      // Old/out-of-order callbacks must not overwrite newer availability.
      _decision = 'invalid_or_stale_sample';
      refreshAvailability();
      if (time == null ||
          !point.latitude.isFinite ||
          !point.longitude.isFinite ||
          point.latitude.abs() > 90 ||
          point.longitude.abs() > 180) {
        markUnavailable();
      }
      return index;
    }
    _seenTime = time;
    _lastValidTime = time;
    final candidates = _project(point)
      ..sort((a, b) {
        final delta = a.separation - b.separation;
        // Deterministic earliest occurrence at an overlapping start/end.
        return delta.abs() < 0.000001
            ? a.progress.meters.compareTo(b.progress.meters)
            : delta.sign.toInt();
      });
    if (candidates.isNotEmpty) {
      _candidateSeparation = candidates.first.separation;
      _candidateMeters = candidates.first.progress.meters;
    }
    // Projection clamps a point beyond the road to its endpoint. The wider
    // 50 m tracking corridor must not turn that into a completed route: use
    // the same 25 m proximity required for observed road travel at the end.
    final rejectedEndpoint = candidates.any((c) => _isDistantEndpoint(c));
    candidates.removeWhere(_isDistantEndpoint);
    _assessDistance(candidates, time);
    if (candidates.isEmpty || candidates.first.separation > 50) {
      _decision = rejectedEndpoint
          ? 'unobserved_route_endpoint'
          : 'outside_tracking_corridor';
      _breakObservation();
      _clearProbe();
      return index;
    }
    final nearest = candidates.first;
    if (progress == null) {
      _acquire(candidates, point, time);
      return index;
    }
    final dt = time.difference(_time!).inMilliseconds / 1000;
    final moved = distance(_anchor!, point);
    // Full observation time is retained. A long gap still requires evidence,
    // rather than granting an unlimited one-sample jump. Even speed-plausible
    // advances >75 m need confirmation. Device accuracy and distance from
    // the road geometry are independent measurements.
    final plausible = moved <= 30 + 60 * dt;
    final budget = 25 + math.min(moved * 1.8, 60 * math.min(dt, 10));
    if (plausible && _advanceStage(candidates, point, time)) return index;
    final local = candidates
        .where(
          (c) =>
              geometry.stageOf(c.progress) == geometry.stageOf(progress!) &&
              c.progress.meters >= progress!.meters - 30 &&
              c.progress.meters <= progress!.meters + budget,
        )
        .firstOrNull;
    if (plausible &&
        !_needsReacquisition &&
        (dt <= 15 || moved < 30) &&
        local != null &&
        local.progress.meters <= progress!.meters + 75 &&
        local.separation <= 50 &&
        local.separation <= nearest.separation + 15) {
      if (_lastLocalMeters != null &&
          local.progress.meters < progress!.meters - 8 &&
          local.progress.meters < _lastLocalMeters! - 1) {
        _observedReverse = true;
      }
      _lastLocalMeters = local.progress.meters;
      if (local.progress.meters >= progress!.meters) _observedReverse = false;
      if (local.progress.meters > progress!.meters + 1) {
        progress = local.progress;
        _journey = null;
      }
      _observe(local, point, time);
      _setStatus(RouteTravelStatus.onRoute);
      _decision = 'continuous_local_match';
      _anchor = point;
      _time = time;
      _clearProbe();
      return index;
    }

    _breakObservation();
    // Prefer the contextual visit during nearby re-entry; consider global
    // recovery only if it is substantially better and unambiguous.
    // A known off-route excursion keeps the tighter entry hysteresis. GPS
    // interruption/matching can recover inside the already accepted corridor;
    // ambiguity and multi-sample proof still apply, independent of confirmation.
    final recoveryRadius = status == RouteTravelStatus.offRoute ? 25 : 50;
    final recovery =
        local != null &&
            local.separation <= recoveryRadius &&
            local.separation <= nearest.separation + 15
        ? local
        : nearest;
    final relevant = recovery == local
        ? candidates
              .where(
                (c) =>
                    geometry.stageOf(c.progress) == geometry.stageOf(progress!),
              )
              .toList()
        : candidates;
    final uncertain = _isAmbiguous(relevant, recovery);
    _candidateSeparation = recovery.separation;
    _candidateMeters = recovery.progress.meters;
    if (!plausible || recovery.separation > recoveryRadius || uncertain) {
      _decision = !plausible
          ? 'implausible_jump'
          : uncertain
          ? 'ambiguous_segment'
          : 'outside_recovery_corridor';
      _clearProbe();
      if (status != RouteTravelStatus.offRoute) {
        _setStatus(RouteTravelStatus.matching, uncertain: uncertain);
      }
      return index;
    }
    // Global reacquisition must never skip from outbound to a later visit on
    // the same road. Stage advancement is handled only at the observed turn.
    if (geometry.stageOf(recovery.progress) > geometry.stageOf(progress!)) {
      _decision = 'unobserved_stage_transition';
      _clearProbe();
      _setStatus(
        status == RouteTravelStatus.offRoute
            ? RouteTravelStatus.offRoute
            : RouteTravelStatus.matching,
        uncertain: true,
      );
      return index;
    }
    if (_observedReverse && recovery.progress.meters < progress!.meters) {
      _decision = 'observed_reverse';
      // This is observed return travel, not an observation gap. Keep its
      // physical anchor fresh while preserving the previously traveled extent.
      _anchor = point;
      _time = time;
      _lastLocalMeters = recovery.progress.meters;
      _clearProbe();
      return index;
    }
    if (status != RouteTravelStatus.offRoute) {
      _setStatus(RouteTravelStatus.matching);
    }
    final ready = _gather(recovery, point, time);
    final along = recovery.progress.meters - _probeStart!.progress.meters;
    final displacement = distance(_probeStartPoint!, point);
    _decision = 'collecting_recovery_evidence';
    final smallBackwardNoise =
        !_observedReverse && recovery.progress.meters >= progress!.meters - 10;
    // An initial match is an estimate, not traveled history. After an
    // interruption, three precise, unambiguous fixes can disprove it even
    // while stopped. Requiring forward motion here otherwise traps an
    // unconfirmed endpoint forever. Never erase observed travel/reversal.
    final disprovenUnobservedProgress =
        !_observedReverse &&
        geometry.length - progress!.meters <= 0.01 &&
        progress!.meters - recovery.progress.meters > 30 &&
        !_confirmed.any((range) => range.end > recovery.progress.meters) &&
        _proofs.every(
          (fix) =>
              fix.candidate.separation <= 25 &&
              distance(fix.point, progress!.position) >
                  fix.candidate.separation + 15,
        );
    if (ready &&
        (recovery.progress.meters >= progress!.meters ||
            smallBackwardNoise ||
            disprovenUnobservedProgress ||
            (!_observedReverse && along >= 8 && displacement >= 8))) {
      _accept(
        recovery,
        point,
        time,
        evidence: List.of(_proofs),
        preserveProgress: smallBackwardNoise,
      );
      if (disprovenUnobservedProgress) {
        _decision = 'unobserved_progress_corrected';
      }
    }
    return index;
  }

  void _accept(
    _Candidate candidate,
    LatLng point,
    DateTime time, {
    bool preserveProgress = false,
    List<({LatLng point, DateTime time, _Candidate candidate})> evidence =
        const [],
  }) {
    if (!preserveProgress &&
        progress != null &&
        candidate.progress.meters < progress!.meters) {
      // A disproven forward match must not leave invented confirmed history.
      final clipped = _confirmed
          .where((r) => r.start < candidate.progress.meters)
          .map(
            (r) =>
                RouteRange(r.start, math.min(r.end, candidate.progress.meters)),
          )
          .toList();
      _confirmed
        ..clear()
        ..addAll(clipped);
    }
    if (!preserveProgress || candidate.progress.meters >= progress!.meters) {
      progress = candidate.progress;
    }
    _decision = evidence.isEmpty ? 'initial_match' : 'recovery_accepted';
    _journey = null;
    _needsReacquisition = false;
    _farCount = 0;
    _farSince = null;
    _setStatus(RouteTravelStatus.onRoute);
    _breakObservation();
    for (final fix in evidence) {
      _observe(fix.candidate, fix.point, fix.time);
    }
    _observe(candidate, point, time);
    _lastLocalMeters = candidate.progress.meters;
    _observedReverse = false;
    _anchor = point;
    _time = time;
    _clearProbe(reason: 'accepted');
  }

  bool _isDistantEndpoint(_Candidate candidate) =>
      geometry.length - candidate.progress.meters <= 0.01 &&
      candidate.separation > 25;

  List<_Candidate> _project(LatLng point) {
    final result = <_Candidate>[];
    final cosLat = math.cos(point.latitude * math.pi / 180);
    for (var i = 0; i < route.length - 1; i++) {
      final a = route[i];
      final b = route[i + 1];
      final ax = (a.longitude - point.longitude) * cosLat * 111195;
      final ay = (a.latitude - point.latitude) * 111195;
      final dx = (b.longitude - a.longitude) * cosLat * 111195;
      final dy = (b.latitude - a.latitude) * 111195;
      final length2 = dx * dx + dy * dy;
      if (length2 == 0) continue;
      final t = (-(ax * dx + ay * dy) / length2).clamp(0.0, 1.0);
      final separation = math.sqrt(
        math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2),
      );
      result.add(
        _Candidate(
          RouteProgress(
            i,
            t,
            t == 0
                ? a
                : t == 1
                ? b
                : LatLng(
                    a.latitude + t * (b.latitude - a.latitude),
                    a.longitude + t * (b.longitude - a.longitude),
                  ),
            cumulative[i] + t * (cumulative[i + 1] - cumulative[i]),
          ),
          separation,
        ),
      );
    }
    return result;
  }
}
