import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';
import 'package:liverride/features/live_tracking/route_tracking_sessions.dart';
import 'package:liverride/features/route_plan/route_map_view.dart';
import 'package:liverride/features/route_plan/route_journey_presentation.dart';

const _route = [LatLng(0, 0), LatLng(0, 0.0018), LatLng(0, 0.0036)];

void main() {
  var time = DateTime.utc(2026, 10, 25);
  late RouteProgressMatcher matcher;
  setUp(() {
    time = DateTime.utc(2026, 10, 25);
    matcher = RouteProgressMatcher(_route, clock: () => time);
  });
  RouteJourney send(double longitude) {
    time = time.add(const Duration(seconds: 2));
    matcher.update(LatLng(0.00001, longitude), time);
    return matcher.journey;
  }

  RouteMapView view(RouteJourney journey) =>
      RouteMapView(checkpoints: const [], route: _route, journey: journey);
  LineOptions blue(RouteJourney journey) =>
      view(journey).routeLines
          .singleWhere((line) => line.lineColor == '#1565C0');

  test(
    '400m start-checkpoint-destination keeps blue from near start to end',
    () {
      var state = send(0.0001);
      expect(state.geometry.length, closeTo(400, 2));
      expect(state.status, RouteTravelStatus.onRoute);
      expect(state.activeStage, 0);
      expect(blue(state).geometry!.first, state.progress!.position);
      expect(blue(state).geometry!.last, _route.last);
      for (var step = 2; step <= 35; step++) {
        state = send(step * 0.0001);
        expect(blue(state).geometry!.first, state.progress!.position);
        expect(blue(state).geometry!.last, _route.last);
        final gray = view(state).routeLines
            .singleWhere((l) => l.lineColor == '#B0B7BF');
        expect(gray.geometry!.last, blue(state).geometry!.first);
      }
      expect(state.geometry.length - state.progress!.meters, lessThan(12));
      state = send(0.0036);
      expect(
        view(state).routeLines.where((l) => l.lineColor == '#1565C0'),
        isEmpty,
      );
    },
  );

  test('middle start has only neutral prefix and blue remaining stage', () {
    final state = send(0.0015);
    final lines = view(state).routeLines;
    final neutral = lines.singleWhere((l) => l.lineColor == '#C79B52');
    expect(neutral.geometry!.first, _route.first);
    expect(neutral.geometry!.last, state.progress!.position);
    expect(blue(state).geometry!.first, neutral.geometry!.last);
    expect(blue(state).geometry!.last, _route.last);
    expect(state.confirmed, isEmpty);
    expect(neutral.geometry!.last.latitude, 0); // Projection, not raw GPS.
  });

  test(
    'GPS not available still shows blue plan without inventing progress',
    () {
      final state = matcher.journey;
      expect(blue(state).geometry, _route);
      expect(blue(state).lineOpacity, 1);
      expect(state.status, RouteTravelStatus.unavailable);
      expect(state.progress, isNull);
      expect(matcher.journey.confirmed, isEmpty);
      expect(RouteJourneyPresentation(state).direction, isNull);
      expect(
        view(state).routeLines.where((l) => l.lineColor == '#B0B7BF'),
        isEmpty,
      );
    },
  );

  test('GPS loss retains blue remainder and previously confirmed history', () {
    send(0.0001);
    final matched = send(0.0002);
    final split = matched.progress;
    final history = matched.confirmed;
    expect(history, isNotEmpty);
    time = time.add(const Duration(seconds: 46));
    matcher.refreshAvailability();
    final stale = matcher.journey;
    expect(stale.status, RouteTravelStatus.unavailable);
    expect(stale.progress, same(split));
    expect(stale.confirmed, history);
    expect(blue(stale).geometry!.first, split!.position);
    expect(blue(stale).geometry!.last, _route.last);
    expect(RouteJourneyPresentation(stale).direction, isNull);
    expect(
      view(stale).routeLines.where((l) => l.lineColor == '#B0B7BF'),
      isNotEmpty,
    );
  });

  test('first valid GPS changes blue plan into a matched remaining route', () {
    expect(blue(matcher.journey).geometry, _route);
    final state = send(0.0001);
    expect(state.status, RouteTravelStatus.onRoute);
    expect(blue(state).geometry!.first, state.progress!.position);
    expect(blue(state).geometry!.last, _route.last);
    expect(state.confirmed, isEmpty);
    expect(RouteJourneyPresentation(state).direction, isNotNull);
  });

  test(
    'ended session and changed geometry cannot reuse old endpoint progress',
    () {
      final sessions = RouteTrackingSessions();
      final old = sessions.open(
        'test-user',
        'test-tour',
        _route,
        clock: () => time,
      );
      old.update(_route.last, time);
      expect(old.progress!.meters, old.geometry.length);
      sessions.endTouring('test-tour');
      final restarted = sessions.open(
        'test-user',
        'test-tour',
        _route,
        clock: () => time,
      );
      expect(restarted.progress, isNull);
      restarted.update(_route.first, time);
      expect(restarted.progress!.meters, 0);
      expect(blue(restarted.journey).geometry!.last, _route.last);
      final changed = sessions.open('test-user', 'test-tour', const [
        LatLng(0, 0),
        LatLng(0.001, 0.0018),
        LatLng(0, 0.0036),
      ]);
      expect(changed.progress, isNull);
      expect(changed, isNot(same(restarted)));
    },
  );

  testWidgets(
    'position update queued during drawing submits newest projected boundary',
    (tester) async {
      RouteJourney matching(RouteJourney j) => RouteJourney(
        geometry: j.geometry,
        progress: j.progress,
        confirmed: j.confirmed,
        status: RouteTravelStatus.matching,
        ambiguous: false,
      );
      final first = matching(send(0.0001));
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = () => _NoMap();
      addTearDown(() => MapLibrePlatform.createInstance = original);
      final controller = _SuspendedController();
      await tester.pumpWidget(MaterialApp(home: view(first)));
      final map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
      map.onMapCreated!(controller);
      map.onStyleLoadedCallback!();
      await tester.pump();
      expect(controller.waiting, isTrue);
      final latest = matching(send(0.0002));
      await tester.pumpWidget(MaterialApp(home: view(latest)));
      controller.resume.complete();
      await tester.pumpAndSettle();
      expect(controller.clears, 2);
      expect(
        controller.recorded
            .singleWhere((l) => l.lineColor == '#1565C0')
            .geometry!
            .first,
        latest.progress!.position,
      );
    },
  );

  testWidgets(
    'style reload during pending addLine cannot cache discarded lines',
    (tester) async {
      final matched = send(0.0001);
      // Direction is independently tested; suppress raster image work in this
      // test so the suspended operation is precisely the final route addLine.
      final journey = RouteJourney(
        geometry: matched.geometry,
        progress: matched.progress,
        confirmed: matched.confirmed,
        status: RouteTravelStatus.matching,
        ambiguous: false,
      );
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = () => _NoMap();
      addTearDown(() => MapLibrePlatform.createInstance = original);
      final controller = _SuspendedController();
      await tester.pumpWidget(MaterialApp(home: view(journey)));
      final map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
      map.onMapCreated!(controller);
      map.onStyleLoadedCallback!();
      await tester.pump();
      expect(controller.waiting, isTrue);
      // Native style replacement discards old sources before delivering its
      // style-loaded event. The old method-channel response can arrive later.
      controller.recorded.clear();
      map.onStyleLoadedCallback!();
      controller.resume.complete();
      await tester.pumpAndSettle();
      expect(controller.clears, 2);
      final remaining = controller.recorded.singleWhere(
        (l) => l.lineColor == '#1565C0',
      );
      expect(remaining.geometry!.first, journey.progress!.position);
      expect(remaining.geometry!.last, _route.last);
    },
  );
}

class _SuspendedController implements MapLibreMapController {
  final recorded = <LineOptions>[];
  final resume = Completer<void>();
  bool waiting = false;
  int clears = 0;
  @override
  final onSymbolTapped = ArgumentCallbacks<Symbol>();
  @override
  Future<void> clearLines() async {
    clears++;
    recorded.clear();
  }

  @override
  Future<Line> addLine(
    LineOptions options, [
    Map<String, dynamic>? data,
  ]) async {
    recorded.add(options);
    if (!waiting && options.lineColor == '#1565C0') {
      waiting = true;
      await resume.future;
    }
    return Line('test-${recorded.length}', options);
  }

  @override
  Future<void> clearCircles() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoMap extends MapLibrePlatform {
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
