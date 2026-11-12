import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/config/map_config.dart';

class RouteResult {
  const RouteResult(
    this.coordinates, {
    required this.usesRoads,
    this.distanceMeters,
    this.durationSeconds,
  });
  final List<LatLng> coordinates;
  final bool usesRoads;
  final double? distanceMeters;
  final int? durationSeconds;
}

class RouteService {
  const RouteService({this.client, this.apiKey});

  final http.Client? client;
  final String? apiKey;

  Future<RouteResult> routeFor(List<LatLng> checkpoints) async {
    if (checkpoints.length < 2) {
      if (kDebugMode) {
        debugPrint('route_geometry source=fallback reason=too_few_checkpoints');
      }
      return RouteResult(checkpoints, usesRoads: false);
    }
    final fallback = RouteResult(checkpoints, usesRoads: false);
    RouteResult useFallback(String reason) {
      if (kDebugMode) {
        debugPrint(
          'route_geometry source=fallback reason=$reason points=${checkpoints.length}',
        );
      }
      return fallback;
    }

    http.Client? ownedClient;
    try {
      final key = apiKey ?? MapConfig.orsApiKey;
      if (key.isEmpty) {
        return useFallback('missing_key');
      }
      final body = jsonEncode({
        'coordinates': checkpoints
            .map((point) => [point.longitude, point.latitude])
            .toList(),
      });
      final requestClient = client ?? (ownedClient = http.Client());
      final response = await requestClient
          .post(
            Uri.parse(MapConfig.openRouteServiceUrl),
            headers: {
              'Authorization': key,
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/geo+json',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        return useFallback('http_${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final features = data['features'] as List<dynamic>?;
      if (features == null || features.isEmpty) {
        return useFallback('no_features');
      }
      final feature = features.first as Map<String, dynamic>;
      final properties = feature['properties'] as Map<String, dynamic>?;
      final summary = properties?['summary'] as Map<String, dynamic>?;
      final geometry = feature['geometry'] as Map<String, dynamic>?;
      final coordinates = geometry?['coordinates'] as List<dynamic>?;
      if (coordinates == null || coordinates.length < 2) {
        return useFallback('no_geometry');
      }
      final points = coordinates.map((raw) {
        final pair = raw as List<dynamic>;
        return LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble());
      }).toList();
      if (kDebugMode) {
        debugPrint('route_geometry source=roads points=${points.length}');
      }
      return RouteResult(
        points,
        usesRoads: true,
        distanceMeters: (summary?['distance'] as num?)?.toDouble(),
        durationSeconds: (summary?['duration'] as num?)?.round(),
      );
    } catch (_) {
      return useFallback('request_or_decode_error');
    } finally {
      ownedClient?.close();
    }
  }
}
