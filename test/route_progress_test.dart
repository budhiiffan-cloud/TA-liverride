import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';
import 'package:liverride/features/route_plan/route_map_view.dart';

class _Journey {
  _Journey(List<LatLng> route) {
    matcher = RouteProgressMatcher(route, clock: () => now);
  }
  final epoch = DateTime.utc(2026, 10, 23);
  late DateTime now = epoch;
  late RouteProgressMatcher matcher;
  RouteProgress? send(double longitude, int seconds, {double latitude = 0}) {
    now = epoch.add(Duration(seconds: seconds));
    matcher.update(LatLng(latitude, longitude), now);
    return matcher.progress;
  }
}

void main() {
  const longRoute = [LatLng(0, 0), LatLng(0, 0.03)];
  RouteMapView view(List<LatLng> route, RouteProgress? progress) =>
      RouteMapView(
        checkpoints: const [],
        route: route,
        routeProgress: progress,
      );

  test('MapLibre line options meet at projection inside a long segment', () {
    final source = List<LatLng>.of(longRoute);
    final original = List<LatLng>.of(source);
    final journey = _Journey(source);
    final progress = journey.send(0.015, 0, latitude: 0.0001)!;
    expect(progress.segment, 0);
    expect(progress.fraction, closeTo(0.5, 1e-8));
    expect(progress.meters, closeTo(1668, 3));
    expect(progress.position, const LatLng(0, 0.015));
    final options = view(source, progress).routeLines;
    expect(options.map((l) => l.lineColor), ['#B0B7BF', '#1565C0']);
    expect(options[0].geometry, [source.first, progress.position]);
    expect(options[1].geometry, [progress.position, source.last]);
    expect(
      identical(options[0].geometry!.last, options[1].geometry!.first),
      isTrue,
    );
    expect(source, original);
    source.add(const LatLng(0, 0.04));
    expect(journey.matcher.route, original); // Matcher owns an immutable copy.
    expect(() => journey.matcher.route.clear(), throwsUnsupportedError);
  });

  test(
    'start, end and duplicate vertices do not add diagonal split geometry',
    () {
      const route = [
        LatLng(0, 0),
        LatLng(0, 0),
        LatLng(0, 0.01),
        LatLng(0, 0.01),
        LatLng(0.01, 0.01),
      ];
      final journey = _Journey(route);
      var progress = journey.send(0, 0)!;
      var lines = view(route, progress).routeLines;
      expect(
        lines.where((l) => l.lineColor == '#B0B7BF').expand((l) => l.geometry!),
        everyElement(route.first),
      );
      expect(lines.last.geometry!.last, route.last);
      journey.matcher.reset();
      progress = journey.send(0.01, 1, latitude: 0.01)!;
      lines = view(route, progress).routeLines;
      expect(lines, hasLength(1));
      expect(lines.single.lineColor, '#B0B7BF');
      expect(lines.single.geometry, route);
      expect(route, hasLength(5));
    },
  );

  test(
    'empty/single/duplicate-only route and no-progress callers remain safe',
    () {
      for (final route in <List<LatLng>>[
        [],
        [const LatLng(0, 0)],
        [const LatLng(0, 0), const LatLng(0, 0)],
      ]) {
        final journey = _Journey(route);
        expect(journey.send(0, 0), isNull);
        expect(view(route, null).routeLines.length, route.length < 2 ? 0 : 1);
      }
      final lines = view(longRoute, null).routeLines;
      expect(lines.single.lineColor, '#1565C0');
      expect(lines.single.geometry, longRoute);
      final legacy = RouteMapView(
        checkpoints: const [],
        route: longRoute,
        routeProgressIndex: 1,
      );
      expect(legacy.routeLines.single.lineColor, '#B0B7BF');
    },
  );

  test('GPS resumes >630 m ahead only after three consistent samples', () {
    final journey = _Journey(longRoute);
    final before = journey.send(0.001, 0);
    expect(journey.send(0.012, 60), same(before));
    expect(journey.send(0.0121, 62), same(before));
    final recovered = journey.send(0.0122, 64)!;
    expect(recovered.meters, greaterThan(before!.meters + 1000));
    expect(journey.send(0.0123, 66)!.meters, greaterThan(recovered.meters));
  });

  test('resumed GPS can confirm a rider already stopped after a long gap', () {
    final journey = _Journey(longRoute);
    final before = journey.send(0.001, 0);
    expect(journey.send(0.012, 60), same(before));
    expect(journey.send(0.012, 75), same(before));
    expect(journey.send(0.012, 90)!.meters, greaterThan(1300));
  });

  test('single forward/backward spikes and off-road samples hold progress', () {
    final journey = _Journey(longRoute);
    final start = journey.send(0.01, 0);
    expect(journey.send(0.029, 1), same(start));
    expect(journey.send(0.001, 2), same(start));
    expect(journey.send(0.011, 3, latitude: 0.01), same(start));
    expect(journey.send(0.0101, 4)!.meters, greaterThan(start!.meters));
    final next = journey.matcher.progress;
    // A plausible long-gap spike still cannot jump progress on its own.
    expect(journey.send(0.025, 60), same(next));
    expect(journey.send(0.0102, 62)!.meters, lessThan(1200));
  });

  test('large speed-plausible one-sample jump still needs confirmation', () {
    final journey = _Journey(longRoute);
    final start = journey.send(0.01, 0);
    // 111 m / 2 s is inside the generous physical ceiling, but is still
    // too large to recolor immediately from one observation.
    expect(journey.send(0.011, 2), same(start));
    expect(journey.send(0.0101, 4)!.meters, lessThan(1140));
  });

  test('stale/null/future/out-of-order timestamps cannot poison recovery', () {
    final journey = _Journey(longRoute);
    final start = journey.send(0.001, 0);
    journey.now = journey.epoch.add(const Duration(seconds: 100));
    for (final at in <DateTime?>[
      null,
      journey.epoch,
      journey.epoch.subtract(const Duration(days: 1)),
      journey.now.add(const Duration(seconds: 6)),
    ]) {
      journey.matcher.update(const LatLng(0, 0.025), at);
      expect(journey.matcher.progress, same(start));
    }
    journey.send(0.012, 100);
    journey.matcher.update(
      const LatLng(0, 0.02),
      journey.epoch.add(const Duration(seconds: 99)),
    );
    journey.matcher.update(const LatLng(0, 0.02), journey.now);
    expect(journey.matcher.progress, same(start));
    journey.send(0.0121, 102);
    expect(journey.send(0.0122, 104)!.meters, greaterThan(1300));
    // Invalid coordinates also leave both anchors and ordering untouched.
    final recovered = journey.matcher.progress;
    journey.matcher.update(
      const LatLng(double.nan, 0),
      journey.now.add(const Duration(seconds: 1)),
    );
    expect(journey.matcher.progress, same(recovered));
  });

  test(
    'wrong initial match ahead corrects backwards after forward evidence',
    () {
      final journey = _Journey(longRoute);
      final wrong = journey.send(0.02, 0);
      expect(journey.send(0.005, 40), same(wrong));
      expect(journey.send(0.0051, 42), same(wrong));
      final corrected = journey.send(0.0052, 44)!;
      expect(corrected.meters, lessThan(wrong!.meters - 1000));
      final options = view(longRoute, corrected).routeLines;
      expect(options[0].geometry!.last.longitude, closeTo(0.0052, 1e-9));
      expect(options[1].geometry!.first, options[0].geometry!.last);
      expect(journey.send(0.0053, 46)!.meters, greaterThan(corrected.meters));
    },
  );

  test(
    'wrong nearby return branch corrects to actual forward-going branch',
    () {
      const hairpin = [
        LatLng(0, 0),
        LatLng(0, 0.02),
        LatLng(0.0003, 0.02),
        LatLng(0.0003, 0),
      ];
      final journey = _Journey(hairpin);
      final wrong = journey.send(0.005, 0, latitude: 0.0003);
      expect(wrong!.segment, 2);
      expect(journey.send(0.005, 2), same(wrong));
      expect(journey.send(0.0051, 4), same(wrong));
      final corrected = journey.send(0.0052, 6)!;
      expect(corrected.segment, 0);
      expect(corrected.meters, lessThan(wrong.meters - 1000));
    },
  );

  test('inconsistent evidence and a second GPS gap restart confirmation', () {
    final journey = _Journey(longRoute);
    final before = journey.send(0.001, 0);
    expect(journey.send(0.012, 60), same(before));
    expect(journey.send(0.0121, 62), same(before));
    // A second observation gap must not reuse the first two samples.
    expect(journey.send(0.015, 100), same(before));
    expect(journey.send(0.0151, 102), same(before));
    expect(journey.send(0.0152, 104)!.meters, greaterThan(1600));
  });

  test(
    'distant stationary/noisy backward candidates do not establish direction',
    () {
      final journey = _Journey(longRoute);
      final before = journey.send(0.02, 0);
      for (var i = 0; i < 10; i++) {
        expect(
          journey.send(0.005 + (i.isEven ? 0.000001 : 0), 60 + i * 2),
          same(before),
        );
      }
    },
  );

  test('small GPS noise never oscillates progress', () {
    final journey = _Journey(longRoute);
    var previous = journey.send(0.01, 0)!.meters;
    for (var i = 1; i <= 30; i++) {
      final progress = journey.send(
        0.01 + (i.isEven ? 0.000004 : -0.000004),
        i,
      )!;
      expect(progress.meters, greaterThanOrEqualTo(previous));
      expect(progress.meters, lessThan(previous + 1));
      previous = progress.meters;
    }
  });

  test('actually riding backwards is not treated as a wrong forward match', () {
    final journey = _Journey(longRoute);
    final start = journey.send(0.015, 0);
    for (var i = 1; i <= 12; i++) {
      expect(journey.send(0.015 - i * 0.0002, i * 2), same(start));
    }
    // Once reversal was observed, returning forward below the high-water mark
    // is a return trip, not evidence that the earlier match was wrong.
    for (var i = 1; i <= 8; i++) {
      expect(journey.send(0.0126 + i * 0.0002, 24 + i * 2), same(start));
    }
    expect(journey.send(0.0151, 42)!.meters, greaterThan(start!.meters));
  });

  test('parallel return/loop is held while branches are ambiguous', () {
    const loop = [
      LatLng(0, -0.001), // Unique approach establishes the outbound visit.
      LatLng(0, 0),
      LatLng(0, 0.02),
      LatLng(0.00008, 0.02),
      LatLng(0.00008, 0),
    ];
    final journey = _Journey(loop);
    final start = journey.send(-0.0005, 0);
    expect(start, isNotNull);
    for (var i = 0; i < 5; i++) {
      expect(
        journey.send(0.012 + i * 0.0001, 60 + i * 2, latitude: 0.000075),
        same(start),
      );
    }
    // Manual reset removes branch context; an overlapping cold start must hold.
    journey.matcher.reset();
    // New policy: after reset, a single overlapping fix cannot choose a visit.
    expect(journey.send(0.005, 80), isNull);
    expect(journey.matcher.journey.ambiguous, isTrue);
  });

  test('crossing/overlapping route cannot supply confident reacquisition', () {
    const route = [
      LatLng(0, -0.001), // Unique approach, not an overlapping cold start.
      LatLng(0, 0),
      LatLng(0, 0.02),
      LatLng(0.01, 0.02),
      LatLng(0, 0.02),
      LatLng(0, 0),
    ];
    final journey = _Journey(route);
    final start = journey.send(-0.0005, 0);
    expect(start, isNotNull);
    for (var i = 0; i < 4; i++) {
      expect(journey.send(0.012 + i * 0.0001, 60 + i * 2), same(start));
    }
  });

  // The widget integration test below invokes the real RouteMapView draw queue
  // with a recording MapLibre controller, rather than testing only a splitter.
  testWidgets(
    'RouteMapView submits projected lines and redraws on correction',
    (tester) async {
      final journey = _Journey(longRoute);
      final wrong = journey.send(0.02, 0);
      final originalPlatform = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = () => _EmptyPlatform();
      addTearDown(() => MapLibrePlatform.createInstance = originalPlatform);
      final controller = _RecordingController();
      await tester.pumpWidget(MaterialApp(home: view(longRoute, wrong)));
      final map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
      map.onMapCreated!(controller);
      map.onStyleLoadedCallback!();
      await tester.pump();
      expect(controller.recordedLines[0].geometry!.last, wrong!.position);
      expect(controller.recordedLines[1].geometry!.first, wrong.position);
      final before = controller.clears;
      // A marker refresh starts the real draw queue without changing progress.
      await tester.pumpWidget(
        MaterialApp(
          home: RouteMapView(
            checkpoints: const [],
            route: longRoute,
            routeProgress: wrong,
            livePositions: <Map<String, dynamic>>[],
          ),
        ),
      );
      await tester.pump();
      expect(controller.clears, before);
      // Reloading style must restore cached route layers.
      map.onStyleLoadedCallback!();
      await tester.pump();
      expect(controller.clears, before + 1);
      journey.send(0.005, 40);
      journey.send(0.0051, 42);
      final corrected = journey.send(0.0052, 44)!;
      await tester.pumpWidget(MaterialApp(home: view(longRoute, corrected)));
      await tester.pump();
      expect(controller.recordedLines[0].geometry!.last, corrected.position);
      expect(controller.recordedLines[1].geometry!.first, corrected.position);
      expect(
        controller.recordedLines[0].geometry!.last.longitude,
        lessThan(wrong.position.longitude),
      );
    },
  );
}

class _RecordingController implements MapLibreMapController {
  final recordedLines = <LineOptions>[];
  int clears = 0;
  @override
  final onSymbolTapped = ArgumentCallbacks<Symbol>();
  @override
  Future<void> clearLines() async {
    clears++;
    recordedLines.clear();
  }

  @override
  Future<void> clearCircles() async {}
  @override
  Future<Line> addLine(
    LineOptions options, [
    Map<String, dynamic>? data,
  ]) async {
    recordedLines.add(options);
    return Line('line-${recordedLines.length}', options);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyPlatform extends MapLibrePlatform {
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
