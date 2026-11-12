import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';
import 'package:liverride/features/live_tracking/route_tracking_sessions.dart';
import 'package:liverride/features/route_plan/route_map_view.dart';
import 'package:liverride/features/route_plan/route_journey_presentation.dart';

const straight = [LatLng(0, 0), LatLng(0, 0.03)];
const outBack = [
  LatLng(0, 0),
  LatLng(0, 0.0004),
  LatLng(0, 0.0008),
  LatLng(0, 0.0004),
  LatLng(0, 0),
];

class _Trip {
  _Trip([List<LatLng> route = straight]) {
    matcher = RouteProgressMatcher(route, clock: () => now);
  }
  final epoch = DateTime.utc(2026, 10, 23);
  late DateTime now = epoch;
  late RouteProgressMatcher matcher;
  RouteJourney send(double longitude, int seconds, {double latitude = 0}) {
    now = epoch.add(Duration(seconds: seconds));
    matcher.update(LatLng(latitude, longitude), now);
    return matcher.journey;
  }
}

void main() {
  test(
    'middle start is neutral; continuous observed interval alone becomes gray',
    () {
      final trip = _Trip();
      var state = trip.send(0.01, 0);
      expect(state.confirmed, isEmpty);
      var lines = RouteMapView(
        checkpoints: const [],
        route: straight,
        journey: state,
      ).routeLines;
      expect(lines.any((l) => l.lineColor == '#B0B7BF'), isFalse);
      expect(lines.first.lineColor, '#C79B52');
      expect(lines.first.geometry!.last, state.progress!.position);
      state = trip.send(0.0101, 2);
      expect(state.confirmed, hasLength(1));
      expect(state.confirmed.single.start, closeTo(1113, 2));
      lines = RouteMapView(
        checkpoints: const [],
        route: straight,
        journey: state,
      ).routeLines;
      final gray = lines.singleWhere((l) => l.lineColor == '#B0B7BF');
      final blue = lines.singleWhere((l) => l.lineColor == '#1565C0');
      expect(gray.geometry!.first, const LatLng(0, 0.01));
      expect(gray.geometry!.last, state.progress!.position);
      expect(blue.geometry!.first, gray.geometry!.last);
      expect(straight, hasLength(2));
    },
  );

  test(
    'GPS dropout restores progress but does not confirm the missing range',
    () {
      final trip = _Trip();
      trip.send(0.001, 0);
      final before = trip.send(0.0011, 2);
      trip.send(0.012, 60);
      trip.send(0.0121, 62);
      final restored = trip.send(0.0122, 64);
      expect(restored.status, RouteTravelStatus.onRoute);
      expect(restored.progress!.meters, greaterThan(1300));
      expect(restored.confirmed, hasLength(2));
      expect(restored.confirmed.first.end, before.confirmed.first.end);
      expect(restored.confirmed.last.start, greaterThan(1300));
      expect(restored.confirmed.first.end, lessThan(150));
    },
  );

  test(
    'sessions reopen with same observations, isolate users/tourings and purge',
    () {
      final sessions = RouteTrackingSessions();
      var now = DateTime.utc(2026);
      final first = sessions.open('a', 'one', straight, clock: () => now);
      first.update(const LatLng(0, 0.001), now);
      now = now.add(const Duration(seconds: 2));
      first.update(const LatLng(0, 0.0011), now);
      first.markUnavailable(); // The real page does this on disposal.
      final reopened = sessions.open('a', 'one', List.of(straight));
      expect(reopened, same(first));
      expect(reopened.journey.confirmed, hasLength(1));
      expect(reopened.status, RouteTravelStatus.unavailable);
      expect(sessions.open('b', 'one', straight).journey.confirmed, isEmpty);
      expect(sessions.open('a', 'two', straight).journey.confirmed, isEmpty);
      sessions.retainUser(
        null,
      ); // Logout even while the tracking page is closed.
      expect(sessions.open('a', 'one', straight), isNot(same(first)));
      final running = sessions.open('a', 'one', straight);
      sessions.endTouring('one');
      expect(sessions.open('a', 'one', straight), isNot(same(running)));
      expect(
        RouteTrackingSessions().open('a', 'one', straight).journey.confirmed,
        isEmpty,
      );
    },
  );

  test(
    'manual rematch keeps observations unless explicitly resetting the session',
    () {
      final trip = _Trip();
      trip.send(0.001, 0);
      trip.send(0.0011, 2);
      trip.matcher.reset(clearObservations: false);
      expect(trip.matcher.progress, isNull);
      expect(trip.matcher.journey.confirmed, hasLength(1));
      trip.matcher.reset();
      expect(trip.matcher.journey.confirmed, isEmpty);
    },
  );

  test('changed route does not apply observations to different geometry', () {
    final sessions = RouteTrackingSessions();
    final first = sessions.open('a', 'one', straight);
    final second = sessions.open('a', 'one', [
      straight.first,
      const LatLng(0.01, 0.03),
    ]);
    expect(second, isNot(same(first)));
    expect(second.journey.confirmed, isEmpty);
  });

  test('page pause/closure breaks continuity even if GPS returns quickly', () {
    final trip = _Trip();
    trip.send(0.001, 0);
    final before = trip.send(0.0011, 2);
    trip.matcher.markUnavailable();
    trip.send(0.0015, 4);
    trip.send(0.0016, 6);
    final returned = trip.send(0.0017, 8);
    expect(returned.status, RouteTravelStatus.onRoute);
    expect(returned.confirmed, hasLength(2));
    expect(returned.confirmed.first.end, before.confirmed.first.end);
    expect(
      returned.confirmed.last.start,
      greaterThan(before.confirmed.first.end + 30),
    );
  });

  test(
    'cold-start overlapping visits need directional evidence; stationary holds',
    () {
      final trip = _Trip(outBack);
      expect(trip.send(0.0002, 0).progress, isNull);
      expect(trip.send(0.0002, 2).progress, isNull);
      expect(trip.send(0.0002, 4).progress, isNull);
      expect(trip.matcher.journey.ambiguous, isTrue);
      trip.matcher.reset();
      expect(trip.send(0, 6).progress, isNull);
      expect(trip.send(0.0001, 8).progress, isNull);
      final acquired = trip.send(0.0002, 10);
      expect(acquired.activeStage, 0);
      expect(acquired.status, RouteTravelStatus.onRoute);
      expect(acquired.confirmed.single.start, closeTo(0, 0.01));
    },
  );

  test(
    'A-B-C-B-A retains visit order and only changes stage after observed turn',
    () {
      final trip = _Trip(outBack);
      trip.send(0, 0);
      trip.send(0.0001, 2);
      trip.send(0.0002, 4);
      trip.send(0.0004, 6);
      trip.send(0.0006, 8);
      final turn = trip.send(0.0008, 10);
      expect(turn.geometry.stages, hasLength(2));
      expect(turn.activeStage, 0);
      expect(trip.send(0.0007, 12).activeStage, 0);
      expect(trip.send(0.0006, 14).activeStage, 0);
      final back = trip.send(0.0005, 16);
      expect(back.activeStage, 1);
      expect(back.progress!.meters, greaterThan(turn.progress!.meters));
      expect(back.confirmed.last.start, greaterThan(turn.progress!.meters));
      final presentation = RouteJourneyPresentation(back);
      expect(presentation.direction!.bearing, closeTo(270, 1));
      final lines = presentation.lines;
      expect(lines.singleWhere((l) => l.lineColor == '#1565C0').lineWidth, 4);
      expect(
        lines.any((l) => l.lineColor == '#B0B7BF' && l.lineWidth == 8),
        isTrue,
      );
      expect(
        lines.any((l) => l.lineColor == '#B0B7BF' && l.lineWidth == 4),
        isTrue,
      );
      // Current return gap is drawn AFTER the older gray outbound visit.
      final activeUnknown = lines.lastIndexWhere(
        (l) => l.lineColor == '#C79B52' && l.lineWidth == 4,
      );
      final olderGray = lines.indexWhere(
        (l) => l.lineColor == '#B0B7BF' && l.lineWidth == 8,
      );
      expect(activeUnknown, greaterThan(olderGray));
    },
  );

  test(
    'GPS gap after an observed turn can recover onto the ordered return visit',
    () {
      const route = [LatLng(0, 0), LatLng(0, 0.02), LatLng(0, 0)];
      final trip = _Trip(route);
      final turn = trip.send(0.02, 0);
      expect(turn.activeStage, 0);
      expect(trip.send(0.015, 60).activeStage, 0);
      expect(trip.send(0.0149, 62).activeStage, 0);
      final returned = trip.send(0.0148, 64);
      expect(returned.activeStage, 1);
      expect(returned.status, RouteTravelStatus.onRoute);
      expect(
        returned.confirmed.single.start,
        greaterThan(turn.progress!.meters + 500),
      );
    },
  );

  test(
    'future overlapping visit uses hollow rails, original road stays centered',
    () {
      final trip = _Trip(outBack);
      trip.send(0, 0);
      trip.send(0.0001, 2);
      final state = trip.send(0.0002, 4);
      final presentation = RouteJourneyPresentation(state);
      final rail = presentation.lines.first;
      expect(rail.lineGapWidth, 10);
      expect(rail.lineWidth, 1.5);
      expect(rail.geometry!.first, outBack[2]);
      expect(rail.geometry!.last, outBack.last);
      expect(presentation.direction!.bearing, closeTo(90, 1));
      expect(state.geometry.route, outBack);
      expect(identical(state.geometry, trip.send(0.0003, 6).geometry), isTrue);
    },
  );

  test('jump onto unrelated later branch is off-context, never a free stage switch', () {
    const hairpin = [
      LatLng(0, 0),
      LatLng(0, 0.02),
      LatLng(0.001, 0.02),
      LatLng(0.001, 0),
    ];
    final trip = _Trip(hairpin);
    final before = trip.send(0.002, 0);
    trip.send(0.0021, 20, latitude: 0.001);
    trip.send(0.0022, 22, latitude: 0.001);
    final away = trip.send(0.0023, 24, latitude: 0.001);
    expect(away.progress, same(before.progress));
    expect(away.activeStage, 0);
    expect(away.status, RouteTravelStatus.offRoute);
    expect(away.ambiguous, isTrue);
  });

  test(
    'outside needs 3 samples/4s; noise and hysteresis do not toggle status',
    () {
      final trip = _Trip();
      trip.send(0.01, 0);
      trip.send(0.01, 2, latitude: 0.0006);
      expect(
        trip.send(0.01, 4, latitude: 0.0006).status,
        RouteTravelStatus.onRoute,
      );
      expect(
        trip.send(0.01, 6, latitude: 0.0003).status,
        RouteTravelStatus.onRoute,
      );
      for (var i = 0; i < 10; i++) {
        expect(
          trip
              .send(0.01, 8 + i * 2, latitude: i.isEven ? 0.0005 : 0.0003)
              .status,
          RouteTravelStatus.onRoute,
        );
      }
      trip.send(0.01, 30, latitude: 0.0006);
      trip.send(0.01, 32, latitude: 0.0006);
      expect(
        trip.send(0.01, 34, latitude: 0.0006).status,
        RouteTravelStatus.offRoute,
      );
      for (var i = 0; i < 4; i++) {
        expect(
          trip.send(0.01, 36 + i * 2, latitude: 0.0004).status,
          RouteTravelStatus.offRoute,
        );
      }
      expect(
        trip.send(0.01, 44, latitude: 0.0001).status,
        RouteTravelStatus.offRoute,
      );
      expect(
        trip.send(0.01, 46, latitude: 0.0001).status,
        RouteTravelStatus.offRoute,
      );
      expect(
        trip.send(0.01, 48, latitude: 0.0001).status,
        RouteTravelStatus.onRoute,
      );
    },
  );

  test(
    'stale or invalid GPS means unavailable, never evidence for outside',
    () {
      final trip = _Trip();
      trip.send(0.01, 0);
      final old = trip.matcher.progress;
      trip.now = trip.epoch.add(const Duration(seconds: 46));
      trip.matcher.refreshAvailability();
      expect(trip.matcher.status, RouteTravelStatus.unavailable);
      trip.matcher.update(const LatLng(0.1, 0.01), trip.epoch);
      expect(trip.matcher.status, RouteTravelStatus.unavailable);
      expect(trip.matcher.progress, same(old));
      trip.matcher.update(const LatLng(double.nan, 0), trip.now);
      expect(trip.matcher.status, RouteTravelStatus.unavailable);
      expect(trip.matcher.journey.confirmed, isEmpty);
    },
  );

  test(
    'off-route return nearby reacquires safely without joining the detour',
    () {
      final trip = _Trip();
      trip.send(0.01, 0);
      final before = trip.send(0.0101, 2);
      trip.send(0.0101, 4, latitude: 0.001);
      trip.send(0.0101, 6, latitude: 0.001);
      expect(
        trip.send(0.0101, 8, latitude: 0.001).status,
        RouteTravelStatus.offRoute,
      );
      trip.send(0.0102, 10);
      trip.send(0.0103, 12);
      final returned = trip.send(0.0104, 14);
      expect(returned.status, RouteTravelStatus.onRoute);
      expect(returned.progress!.meters, greaterThan(before.progress!.meters));
      expect(returned.confirmed, hasLength(2));
      expect(
        returned.confirmed.last.start,
        greaterThan(before.confirmed.last.end),
      );
    },
  );

  test('alternative road far ahead leaves neutral gap after reacquisition', () {
    final trip = _Trip();
    trip.send(0.001, 0);
    final before = trip.send(0.0011, 2);
    trip.send(0.003, 10, latitude: 0.003);
    trip.send(0.004, 12, latitude: 0.003);
    expect(
      trip.send(0.005, 14, latitude: 0.003).status,
      RouteTravelStatus.offRoute,
    );
    trip.send(0.012, 40);
    trip.send(0.0121, 42);
    final returned = trip.send(0.0122, 44);
    expect(returned.status, RouteTravelStatus.onRoute);
    final lines = RouteMapView(
      checkpoints: const [],
      route: straight,
      journey: returned,
    ).routeLines;
    final gaps = lines.where((l) => l.lineColor == '#C79B52');
    expect(
      gaps.any(
        (l) =>
            l.geometry!.first == before.progress!.position &&
            l.geometry!.last.longitude >= 0.012 - 1e-9,
      ),
      isTrue,
    );
    expect(returned.confirmed, hasLength(2));
  });

  testWidgets(
    'real widget draw uses journey ranges, status, future rails and route arrow',
    (tester) async {
      final trip = _Trip(outBack);
      trip.send(0, 0);
      trip.send(0.0001, 2);
      final journey = trip.send(0.0002, 4);
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = () => _NoNativeMap();
      addTearDown(() => MapLibrePlatform.createInstance = original);
      final controller = _MapRecorder();
      await tester.pumpWidget(
        MaterialApp(
          home: RouteMapView(
            checkpoints: const [],
            route: outBack,
            journey: journey,
          ),
        ),
      );
      final map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
      map.onMapCreated!(controller);
      map.onStyleLoadedCallback!();
      // Raster image completion also needs FakeAsync microtasks to be pumped.
      // Wait for the actual layer event, not a single fixed sleep.
      for (var i = 0; i < 100 && !controller.arrowReady.isCompleted; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
      }
      expect(controller.arrowReady.isCompleted, isTrue);
      await tester.pump();
      expect(controller.recorded.any((l) => l.lineGapWidth == 10), isTrue);
      final gray = controller.recorded.singleWhere(
        (l) => l.lineColor == '#B0B7BF',
      );
      final blue = controller.recorded.singleWhere(
        (l) => l.lineColor == '#1565C0',
      );
      expect(gray.geometry!.last, journey.progress!.position);
      expect(blue.geometry!.first, journey.progress!.position);
      expect(controller.arrowBearing, closeTo(90, 1));
      expect(controller.rotationAlignment, 'map');
      final clears = controller.clears;
      await tester.pumpWidget(
        MaterialApp(
          home: RouteMapView(
            checkpoints: const [],
            route: outBack,
            journey: journey,
            livePositions: [],
          ),
        ),
      );
      await tester.pump();
      expect(controller.clears, clears);
      trip.now = trip.epoch.add(const Duration(seconds: 50));
      trip.matcher.refreshAvailability();
      await tester.pumpWidget(
        MaterialApp(
          home: RouteMapView(
            checkpoints: const [],
            route: outBack,
            journey: trip.matcher.journey,
          ),
        ),
      );
      await tester.pump();
      expect(controller.arrowBearing, isNull);
    },
  );

  testWidgets('phone-size panel/legend layout and visual review artifact', (
    tester,
  ) async {
    tester.view.reset();
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final trip = _Trip(outBack);
    trip.send(0, 0);
    trip.send(0.0001, 2);
    final outbound = trip.send(0.0002, 4);
    trip.send(0.0004, 6);
    trip.send(0.0006, 8);
    trip.send(0.0008, 10);
    trip.send(0.0007, 12);
    trip.send(0.0006, 14);
    final journey = trip.send(0.0005, 16);
    final boundary = GlobalKey();
    if (const bool.fromEnvironment('ROUTE_VISUAL_REVIEW')) {
      await tester.runAsync(() async {
        for (final entry in {
          'Review': 'C:/Windows/Fonts/segoeui.ttf',
          'MaterialIcons':
              'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
        }.entries) {
          final font = File(entry.value);
          if (await font.exists()) {
            final loader = FontLoader(entry.key)
              ..addFont(font.readAsBytes().then(ByteData.sublistView));
            await loader.load();
          }
        }
      });
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          fontFamily: const bool.fromEnvironment('ROUTE_VISUAL_REVIEW')
              ? 'Review'
              : null,
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: boundary,
            child: ColoredBox(
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    RouteJourneyPanel(journey: journey),
                    const SizedBox(height: 18),
                    const Text('Pratinjau gaya rute (bukan peta native)'),
                    const SizedBox(height: 12),
                    const Text('Pergi: rel ungu = tahap berikutnya'),
                    SizedBox(
                      height: 80,
                      child: CustomPaint(
                        size: const Size(330, 80),
                        painter: _LinePreview(
                          RouteJourneyPresentation(outbound).lines,
                        ),
                      ),
                    ),
                    const Text('Pulang: garis tengah = tahap aktif'),
                    SizedBox(
                      height: 100,
                      child: CustomPaint(
                        size: const Size(330, 100),
                        painter: _LinePreview(
                          RouteJourneyPresentation(journey).lines,
                        ),
                      ),
                    ),
                    const Text(
                      'Tahap pulang aktif; abu-abu tetap tampak pada tepi jalan yang sama.',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Di jalur'), findsOneWidget);
    expect(find.text('Tahap 2/2'), findsOneWidget);
    if (const bool.fromEnvironment('ROUTE_VISUAL_REVIEW')) {
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('.dart_tool/route_journey_review.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }
    await tester.tap(find.byTooltip('Arti garis dan pengamatan'));
    await tester.pumpAndSettle();
    expect(find.text('Garis perjalanan'), findsOneWidget);
    expect(find.text('Abu-abu tebal: terkonfirmasi dilalui'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _MapRecorder implements MapLibreMapController {
  final recorded = <LineOptions>[];
  final arrowReady = Completer<void>();
  double? arrowBearing;
  String? rotationAlignment;
  int clears = 0;
  @override
  final onSymbolTapped = ArgumentCallbacks<Symbol>();
  @override
  Future<void> clearLines() async {
    clears++;
    recorded.clear();
  }

  @override
  Future<void> clearCircles() async {}
  @override
  Future<Line> addLine(
    LineOptions options, [
    Map<String, dynamic>? data,
  ]) async {
    recorded.add(options);
    return Line('line-${recorded.length}', options);
  }

  @override
  Future<void> addImage(
    String name,
    Uint8List bytes, [
    bool sdf = false,
  ]) async {}
  @override
  Future<void> addGeoJsonSource(
    String sourceId,
    Map<String, dynamic> geojson, {
    String? promoteId,
  }) async {
    await setGeoJsonSource(sourceId, geojson);
  }

  @override
  Future<void> setGeoJsonSource(
    String sourceId,
    Map<String, dynamic> geojson,
  ) async {
    final features = geojson['features'] as List;
    arrowBearing = features.isEmpty
        ? null
        : (features.first['properties']['bearing'] as num).toDouble();
  }

  @override
  Future<void> addSymbolLayer(
    String sourceId,
    String layerId,
    SymbolLayerProperties properties, {
    String? belowLayerId,
    String? sourceLayer,
    double? minzoom,
    double? maxzoom,
    dynamic filter,
    bool enableInteraction = true,
  }) async {
    rotationAlignment = properties.iconRotationAlignment as String;
    if (!arrowReady.isCompleted) arrowReady.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoNativeMap extends MapLibrePlatform {
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LinePreview extends CustomPainter {
  const _LinePreview(this.lines);
  final List<LineOptions> lines;
  @override
  void paint(Canvas canvas, Size size) {
    for (final line in lines) {
      final points = line.geometry!;
      final path = Path();
      for (var i = 0; i < points.length; i++) {
        final x = 15 + points[i].longitude / 0.0008 * (size.width - 30);
        if (i == 0) {
          path.moveTo(x, size.height / 2);
        } else {
          path.lineTo(x, size.height / 2);
        }
      }
      final color = Color(
        0xFF000000 | int.parse(line.lineColor!.substring(1), radix: 16),
      );
      final gap = line.lineGapWidth ?? 0;
      final width = line.lineWidth!;
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = gap > 0 ? gap + 2 * width : width
          ..color = color.withValues(alpha: line.lineOpacity ?? 1),
      );
      if (gap > 0) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = gap
            ..color = Colors.white,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LinePreview oldDelegate) =>
      oldDelegate.lines != lines;
}
