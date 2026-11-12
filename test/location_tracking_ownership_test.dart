import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';
import 'package:liverride/features/route_plan/route_journey_presentation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liverride/features/live_tracking/location_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Gps extends GeolocatorPlatform {
  int activeStreams = 0;
  late StreamController<Position> latest;
  LocationSettings? settings;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    settings = locationSettings;
    latest = StreamController<Position>(
      sync: true,
      onListen: () => activeStreams++,
      onCancel: () => activeStreams--,
    );
    return latest.stream;
  }
}

class _Tracking extends LocationService {
  _Tracking({this.permission});
  final Future<void>? permission;

  @override
  Future<void> requestLocationPermission() async {
    await permission;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Gps gps;
  late GeolocatorPlatform originalGps;
  late List<_Tracking> services;
  Completer<void>? uploadGate;

  setUp(() async {
    originalGps = GeolocatorPlatform.instance;
    gps = _Gps();
    GeolocatorPlatform.instance = gps;
    services = [];
    uploadGate = null;
    SharedPreferences.setMockInitialValues({});
    final payload = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'sub': 'rider-test',
              'exp':
                  DateTime.now()
                      .add(const Duration(hours: 1))
                      .millisecondsSinceEpoch ~/
                  1000,
            }),
          ),
        )
        .replaceAll('=', '');
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        persistSession: false,
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/live_positions')) {
          await uploadGate?.future;
        }
        final body = request.url.path.startsWith('/auth/')
            ? {
                'access_token': 'eyJhbGciOiJIUzI1NiJ9.$payload.test',
                'refresh_token': 'test-refresh',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': {
                  'id': 'rider-test',
                  'aud': 'authenticated',
                  'role': 'authenticated',
                  'email': 'rider@example.com',
                  'created_at': '2026-10-23T00:00:00Z',
                },
              }
            : request.url.path.endsWith('/tourings')
            ? {'status': 'RUNNING'}
            : {'id': 'participant-test'};
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'rider@example.com',
      password: 'test-password',
    );
  });

  tearDown(() async {
    for (final service in services) {
      await service.stopTracking();
    }
    GeolocatorPlatform.instance = originalGps;
    await Supabase.instance.dispose();
  });

  _Tracking tracking({Future<void>? permission}) {
    final service = _Tracking(permission: permission);
    services.add(service);
    return service;
  }

  test('one-second GPS updates advance blue route without waiting for server; heading accumulates small steps', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final gate = Completer<void>();
    uploadGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    var time = DateTime.utc(2026, 11, 7);
    const route = [LatLng(0, 0), LatLng(0, 0.002)];
    final matcher = RouteProgressMatcher(route, clock: () => time);
    final updates = <LocationPositionUpdate>[];
    final service = tracking();
    await service.startTracking(
      'touring-a',
      onPositionUpdate: (update) {
        updates.add(update);
        matcher.update(
          LatLng(update.latitude, update.longitude),
          update.recordedAt,
          accuracy: update.accuracy,
        );
      },
    );
    expect(gps.settings, isA<AndroidSettings>());
    expect(
      (gps.settings as AndroidSettings).intervalDuration,
      const Duration(seconds: 1),
    );
    expect(gps.settings!.distanceFilter, 1);
    Position sample(int step, {double accuracy = 5}) => Position(
      latitude: 0,
      longitude: step * 0.00001,
      timestamp: time,
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 1.1,
      speedAccuracy: 0,
    );
    for (var step = 0; step <= 6; step++) {
      time = DateTime.utc(2026, 11, 7).add(Duration(seconds: step));
      gps.latest.add(sample(step));
      if (step > 0) {
        final blue = RouteJourneyPresentation(matcher.journey).lines
            .singleWhere((line) => line.lineColor == '#1565C0');
        expect(
          blue.geometry!.first.longitude,
          closeTo(step * 0.00001, 0.0000001),
        );
      }
    }
    expect(gate.isCompleted, false);
    expect(updates, hasLength(7));
    expect(updates.last.heading, closeTo(90, 0.1));
    expect(matcher.progress!.meters, greaterThan(6));
    // Frequent updates still reject duplicate timestamps and inaccurate fixes.
    gps.latest.add(sample(7));
    time = time.add(const Duration(seconds: 1));
    gps.latest.add(sample(8, accuracy: 60));
    expect(updates, hasLength(7));
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await service.stopTracking();
  });

  test('halaman baru mengambil sesi yang sama tanpa dua stream GPS', () async {
    final first = tracking();
    final second = tracking();
    await first.startTracking('touring-a');
    expect(gps.activeStreams, 1);
    await second.startTracking('touring-a');
    expect(gps.activeStreams, 1);
    expect(first.isTracking, isFalse);
    expect(second.isTracking, isTrue);
    await first.stopTracking();
    expect(gps.activeStreams, 1);
    await second.stopTracking();
    expect(gps.activeStreams, 0);
  });

  test(
    'start lama tidak hidup kembali setelah kepemilikan berpindah',
    () async {
      final permission = Completer<void>();
      final first = tracking(permission: permission.future);
      final second = tracking();
      final pending = expectLater(
        first.startTracking('touring-a'),
        throwsA(isA<LocationServiceException>()),
      );
      await Future<void>.delayed(Duration.zero);
      await second.startTracking('touring-a');
      permission.complete();
      await pending;
      expect(gps.activeStreams, 1);
    },
  );

  test(
    'menutup halaman saat start belum selesai membatalkan tracking',
    () async {
      final service = tracking();
      final pending = expectLater(
        service.startTracking('touring-a'),
        throwsA(isA<LocationServiceException>()),
      );
      await service.stopTracking();
      await pending;
      expect(gps.activeStreams, 0);
    },
  );

  test('kepemilikan dipisahkan berdasarkan touring', () async {
    final first = tracking();
    final second = tracking();
    await first.startTracking('touring-a');
    await second.startTracking('touring-b');
    expect(gps.activeStreams, 2);
  });
}
