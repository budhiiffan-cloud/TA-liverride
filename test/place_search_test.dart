import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:geolocator/geolocator.dart';
import 'package:liverride/features/touring/touring_route_picker_page.dart';
import 'package:liverride/features/route_plan/route_map_view.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/route_plan/place_search_service.dart';
import 'package:liverride/features/touring/place_search_page.dart';

void main() {
  testWidgets(
    'late GPS keeps manual start; explicit use-location replaces it',
    (tester) async {
      final oldMap = MapLibrePlatform.createInstance;
      final oldGps = GeolocatorPlatform.instance;
      final gps = _Gps();
      MapLibrePlatform.createInstance = () => _MapPlatform();
      GeolocatorPlatform.instance = gps;
      addTearDown(() {
        MapLibrePlatform.createInstance = oldMap;
        GeolocatorPlatform.instance = oldGps;
      });
      await tester.pumpWidget(
        const MaterialApp(home: TouringRoutePickerPage()),
      );
      await tester.pump();
      RouteMapView map() =>
          tester.widget<RouteMapView>(find.byType(RouteMapView));
      expect(map().checkpoints, isEmpty);
      const manual = LatLng(-7.9, 112.1);
      map().onMapClick!(manual);
      await tester.pump();
      gps.pending.complete(_position());
      await tester.pumpAndSettle();
      expect(map().showMyLocation, isTrue);
      expect(map().checkpoints.single['latitude'], manual.latitude);
      await tester.tap(find.text('Gunakan lokasi saya sebagai titik awal'));
      await tester.pumpAndSettle();
      expect(map().checkpoints.single['latitude'], -7.8);
      expect(map().checkpoints.single['longitude'], 112);
      expect(find.textContaining('Lokasi saya ('), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'search preserves coordinate order and rejects malformed places',
    () async {
      final service = PlaceSearchService(
        apiKey: 'test',
        client: MockClient((request) async {
          expect(request.url.queryParameters['text'], 'SPBU Kediri');
          expect(request.url.queryParameters['boundary.country'], 'IDN');
          expect(request.url.queryParameters['focus.point.lat'], '-7.8');
          expect(request.headers['Authorization'], 'test');
          return http.Response(
            jsonEncode({
              'features': [
                {
                  'geometry': {
                    'coordinates': [112.01, -7.81],
                  },
                  'properties': {'label': 'SPBU Kediri'},
                },
                {
                  'geometry': {
                    'coordinates': [112, 999],
                  },
                  'properties': {'label': 'Invalid'},
                },
                {
                  'geometry': {'coordinates': []},
                  'properties': {},
                },
              ],
            }),
            200,
          );
        }),
      );
      final places = await service.search(
        ' SPBU Kediri ',
        focus: const LatLng(-7.8, 112),
      );
      expect(places, hasLength(1));
      expect(places.single.point, const LatLng(-7.81, 112.01));
    },
  );

  test(
    'empty query avoids network and server failure remains retryable',
    () async {
      var calls = 0;
      final service = PlaceSearchService(
        apiKey: 'test',
        client: MockClient((_) async {
          calls++;
          return http.Response('unavailable', 429);
        }),
      );
      expect(await service.search('ab'), isEmpty);
      expect(calls, 0);
      await expectLater(service.search('Kediri'), throwsStateError);
      expect(calls, 1);
    },
  );

  testWidgets(
    'search submits explicitly and choosing a result returns its coordinates',
    (tester) async {
      PlaceResult? selected;
      var requests = 0;
      final service = PlaceSearchService(
        apiKey: 'test',
        client: MockClient((_) async {
          requests++;
          return http.Response(
            jsonEncode({
              'features': [
                {
                  'geometry': {
                    'coordinates': [112, -7.8],
                  },
                  'properties': {'label': 'Titik kumpul Kediri'},
                },
              ],
            }),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await Navigator.of(context).push<PlaceResult>(
                    MaterialPageRoute(
                      builder: (_) => PlaceSearchPage(
                        title: 'Cari titik awal',
                        service: service,
                      ),
                    ),
                  );
                },
                child: const Text('Pilih'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Pilih'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kediri');
      expect(requests, 0);
      await tester.tap(find.byTooltip('Cari lokasi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Titik kumpul Kediri'));
      await tester.pumpAndSettle();
      expect(selected?.point, const LatLng(-7.8, 112));
      expect(selected?.label, 'Titik kumpul Kediri');
    },
  );
}

Position _position() => Position(
  longitude: 112,
  latitude: -7.8,
  timestamp: DateTime(2026),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

class _Gps extends GeolocatorPlatform {
  final pending = Completer<Position>();
  int calls = 0;
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      calls++ == 0 ? pending.future : Future.value(_position());
}

class _MapPlatform extends MapLibrePlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox();
}
