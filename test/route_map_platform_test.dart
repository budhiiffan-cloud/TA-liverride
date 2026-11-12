import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';
import 'package:liverride/features/route_plan/route_map_view.dart';

void main() {
  testWidgets(
    'geofence follows leader, hides and restores after style reload',
    (tester) async {
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = () => _PlatformRecorder();
      addTearDown(() => MapLibrePlatform.createInstance = original);
      final platform = _PlatformRecorder();
      late MapLibreMap map;
      final controller = MapLibreMapController(
        maplibrePlatform: platform,
        annotationOrder: const [AnnotationType.line, AnnotationType.circle],
        annotationConsumeTapEvents: const [],
        onStyleLoadedCallback: () => map.onStyleLoadedCallback!(),
      );
      Future<void> show(LatLng? center) async {
        await tester.pumpWidget(
          MaterialApp(
            home: RouteMapView(
              checkpoints: const [],
              route: const [],
              geofenceCenter: center,
            ),
          ),
        );
        map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
      }

      const source = 'leader-geofence-source';
      await show(const LatLng(-7.8, 112));
      map.onMapCreated!(controller);
      expect(platform.sources.containsKey(source), isFalse);
      platform.onMapStyleLoadedPlatform.call(null);
      await tester.pumpAndSettle();
      final first = jsonEncode(platform.sources[source]);
      expect((platform.sources[source]!['features'] as List), hasLength(1));
      expect(platform.fillBelow, controller.lineManager!.layerIds.first);
      await show(const LatLng(-7.9, 112.1));
      await tester.pumpAndSettle();
      final moved = jsonEncode(platform.sources[source]);
      expect(moved, isNot(first));
      platform.sources.clear();
      platform.onMapStyleLoadedPlatform.call(null);
      await tester.pumpAndSettle();
      expect(jsonEncode(platform.sources[source]), moved);
      await show(null);
      await tester.pumpAndSettle();
      expect(platform.sources[source]!['features'], isEmpty);
      await show(const LatLng(-7.8, 112));
      await tester.pumpAndSettle();
      expect(jsonEncode(platform.sources[source]), first);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'real MapLibre controller creates layers, updates sources and restores style',
    (tester) async {
      const route = [LatLng(0, 0), LatLng(0, 0.0036)];
      var now = DateTime.utc(2026, 10, 25);
      final matcher = RouteProgressMatcher(route, clock: () => now);
      matcher.update(const LatLng(0, 0.0006), now);
      now = now.add(const Duration(seconds: 2));
      matcher.update(const LatLng(0, 0.0008), now);
      RouteJourney state() => RouteJourney(
        geometry: matcher.geometry,
        progress: matcher.progress,
        confirmed: matcher.journey.confirmed,
        status: RouteTravelStatus.matching,
        ambiguous: false,
      );
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = () => _PlatformRecorder();
      addTearDown(() => MapLibrePlatform.createInstance = original);
      final platform = _PlatformRecorder();
      var styleLoads = 0;
      late MapLibreMap map;
      final controller = MapLibreMapController(
        maplibrePlatform: platform,
        annotationOrder: const [AnnotationType.line, AnnotationType.circle],
        annotationConsumeTapEvents: const [],
        onStyleLoadedCallback: () {
          styleLoads++;
          map.onStyleLoadedCallback!();
        },
      );
      Future<void> showJourney() async {
        await tester.pumpWidget(
          MaterialApp(
            home: RouteMapView(
              checkpoints: const [],
              route: route,
              journey: state(),
            ),
          ),
        );
        map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
      }

      await showJourney();
      map.onMapCreated!(controller);
      // Before the native style-loaded event there must be no source submission.
      expect(platform.sources, isEmpty);
      platform.onMapStyleLoadedPlatform.call(null);
      await tester.pumpAndSettle();
      expect(styleLoads, 1);
      expect(platform.lineStyles, hasLength(2)); // Plain and pattern managers.
      final paint = platform.lineStyles.first;
      expect(paint['line-color'], ['get', 'lineColor']);
      expect(paint['line-width'], ['get', 'lineWidth']);
      expect(paint['line-gap-width'], ['get', 'lineGapWidth']);
      List<dynamic> features() => platform.sources.values
          .map((s) => s['features'] as List)
          .firstWhere(
            (f) =>
                f.any((item) => item['properties']['lineColor'] == '#1565C0'),
          );
      void verify() {
        final submitted = features();
        expect(submitted.map((f) => f['properties']['lineColor']), [
          '#C79B52',
          '#B0B7BF',
          '#FFFFFF',
          '#1565C0',
        ]);
        expect(submitted.map((f) => f['properties']['lineWidth']), [
          8,
          8,
          6,
          4,
        ]);
        expect(submitted.last['properties']['lineOpacity'], 1);
        final split = matcher.progress!.position;
        final gray = submitted[1]['geometry']['coordinates'] as List;
        final blue = submitted.last['geometry']['coordinates'] as List;
        expect(gray.last, [split.longitude, split.latitude]);
        expect(blue.first, gray.last);
        expect(blue.last, [route.last.longitude, route.last.latitude]);
      }

      verify();
      now = now.add(const Duration(seconds: 2));
      matcher.update(const LatLng(0, 0.001), now);
      await showJourney();
      await tester.pumpAndSettle();
      verify();
      platform.onMapStyleLoadedPlatform.call(null);
      await tester.pumpAndSettle();
      expect(styleLoads, 2);
      expect(platform.lineStyles, hasLength(4));
      verify();
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}

// Only the native boundary is replaced. The real controller and annotation
// managers generate GeoJSON, style expressions, layer order and source updates.
class _PlatformRecorder extends MapLibrePlatform {
  String? fillBelow;
  final sources = <String, Map<String, dynamic>>{};
  final lineStyles = <Map<String, dynamic>>[];
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox();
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
    sources[sourceId] = jsonDecode(jsonEncode(geojson)) as Map<String, dynamic>;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #addFillLayer) {
      fillBelow = invocation.namedArguments[#belowLayerId] as String?;
    }
    if (invocation.memberName == #addLineLayer) {
      lineStyles.add(
        Map<String, dynamic>.from(invocation.positionalArguments[2] as Map),
      );
    }
    if (invocation.memberName == #removeSource) {
      sources.remove(invocation.positionalArguments.first);
    }
    return Future<void>.value();
  }
}
