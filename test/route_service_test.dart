import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/route_plan/route_service.dart';

void main() {
  final checkpoints = [const LatLng(-6.2, 106.8), const LatLng(-6.3, 106.9)];

  test(
    'membaca geometri jalan dari GeoJSON dengan urutan koordinat yang benar',
    () async {
      http.Request? capturedRequest;
      final client = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'features': [
              {
                'properties': {
                  'summary': {'distance': 45321.7, 'duration': 4820.4},
                },
                'geometry': {
                  'coordinates': [
                    [106.8, -6.2],
                    [106.85, -6.25],
                    [106.9, -6.3],
                  ],
                },
              },
            ],
          }),
          200,
        );
      });
      final result = await RouteService(
        client: client,
        apiKey: 'kunci-uji',
      ).routeFor(checkpoints);
      expect(capturedRequest?.method, 'POST');
      expect(capturedRequest?.headers['authorization'], 'kunci-uji');
      expect(
        capturedRequest?.headers['content-type'],
        'application/json; charset=utf-8',
      );
      expect(
        capturedRequest?.url.queryParameters.containsKey('api_key'),
        isFalse,
      );
      final sent =
          jsonDecode(capturedRequest!.body)['coordinates'] as List<dynamic>;
      expect((sent[0] as List<dynamic>)[0], closeTo(106.8, 0.000001));
      expect((sent[0] as List<dynamic>)[1], closeTo(-6.2, 0.000001));
      expect((sent[1] as List<dynamic>)[0], closeTo(106.9, 0.000001));
      expect((sent[1] as List<dynamic>)[1], closeTo(-6.3, 0.000001));
      expect(result.usesRoads, isTrue);
      expect(result.coordinates, hasLength(3));
      expect(result.coordinates[1].latitude, -6.25);
      expect(result.coordinates[1].longitude, closeTo(106.85, 0.000001));
      expect(result.distanceMeters, closeTo(45321.7, 0.000001));
      expect(result.durationSeconds, 4820);
    },
  );

  test('berhasil mengambil geometri jalan dari OSRM jika ORS gagal', () async {
    final client = MockClient((request) async {
      if (request.url.host.contains('openrouteservice')) {
        return http.Response('Unauthorized', 401);
      }
      return http.Response(
        jsonEncode({
          'code': 'Ok',
          'routes': [
            {
              'distance': 8320.5,
              'duration': 745.0,
              'geometry': {
                'coordinates': [
                  [106.8, -6.2],
                  [106.82, -6.22],
                  [106.9, -6.3],
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    final result = await RouteService(client: client).routeFor(checkpoints);
    expect(result.usesRoads, isTrue);
    expect(result.coordinates, hasLength(3));
    expect(result.coordinates[1].latitude, -6.22);
    expect(result.coordinates[1].longitude, closeTo(106.82, 0.000001));
    expect(result.distanceMeters, closeTo(8320.5, 0.000001));
    expect(result.durationSeconds, 745);
  });

  test('kembali ke garis antar checkpoint ketika API gagal', () async {
    final client = MockClient(
      (_) async => http.Response('Batas permintaan', 429),
    );
    final result = await RouteService(
      client: client,
      apiKey: 'kunci-uji',
    ).routeFor(checkpoints);
    expect(result.usesRoads, isFalse);
    expect(result.coordinates, checkpoints);
    expect(result.distanceMeters, isNull);
    expect(result.durationSeconds, isNull);
  });

  test('kembali ke garis antar checkpoint ketika GeoJSON rusak', () async {
    final client = MockClient((_) async => http.Response('{tidak-valid', 200));
    final result = await RouteService(
      client: client,
      apiKey: 'kunci-uji',
    ).routeFor(checkpoints);
    expect(result.usesRoads, isFalse);
    expect(result.coordinates, checkpoints);
  });
}
