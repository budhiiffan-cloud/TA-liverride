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

    http.Client? ownedClient;
    try {
      final requestClient = client ?? (ownedClient = http.Client());

      // 1. Coba OpenRouteService terlebih dahulu jika API key tersedia.
      final key = apiKey ?? MapConfig.orsApiKey;
      if (key.isNotEmpty) {
        final orsResult = await _tryOrs(requestClient, key, checkpoints);
        if (orsResult != null) return orsResult;
      }

      // 2. Cadangan otomatis: OSRM (Open Source Routing Machine, gratis tanpa API key).
      final osrmResult = await _tryOsrm(requestClient, checkpoints);
      if (osrmResult != null) return osrmResult;

      if (kDebugMode) {
        debugPrint(
          'route_geometry source=fallback reason=all_providers_failed points=${checkpoints.length}',
        );
      }
      return fallback;
    } catch (_) {
      return fallback;
    } finally {
      ownedClient?.close();
    }
  }

  Future<RouteResult?> _tryOrs(
    http.Client requestClient,
    String key,
    List<LatLng> checkpoints,
  ) async {
    try {
      final body = jsonEncode({
        'coordinates': checkpoints
            .map((point) => [point.longitude, point.latitude])
            .toList(),
      });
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
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final features = data['features'] as List<dynamic>?;
      if (features == null || features.isEmpty) return null;
      final feature = features.first as Map<String, dynamic>;
      final properties = feature['properties'] as Map<String, dynamic>?;
      final summary = properties?['summary'] as Map<String, dynamic>?;
      final geometry = feature['geometry'] as Map<String, dynamic>?;
      final coordinates = geometry?['coordinates'] as List<dynamic>?;
      if (coordinates == null || coordinates.length < 2) return null;
      final points = coordinates.map((raw) {
        final pair = raw as List<dynamic>;
        return LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble());
      }).toList();
      if (kDebugMode) {
        debugPrint('route_geometry source=ors points=${points.length}');
      }
      return RouteResult(
        points,
        usesRoads: true,
        distanceMeters: (summary?['distance'] as num?)?.toDouble(),
        durationSeconds: (summary?['duration'] as num?)?.round(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<RouteResult?> _tryOsrm(
    http.Client requestClient,
    List<LatLng> checkpoints,
  ) async {
    try {
      final coordsParam = checkpoints
          .map((point) => '${point.longitude},${point.latitude}')
          .join(';');
      final uri = Uri.parse(
        '${MapConfig.osrmUrl}/$coordsParam?overview=full&geometries=geojson',
      );
      final response = await requestClient
          .get(uri)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['code'] != 'Ok') return null;
      final routes = data['routes'] as List<dynamic>?;
      if (routes == null || routes.isEmpty) return null;
      final route = routes.first as Map<String, dynamic>;
      final geometry = route['geometry'] as Map<String, dynamic>?;
      final coordinates = geometry?['coordinates'] as List<dynamic>?;
      if (coordinates == null || coordinates.length < 2) return null;
      final points = coordinates.map((raw) {
        final pair = raw as List<dynamic>;
        return LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble());
      }).toList();
      if (kDebugMode) {
        debugPrint('route_geometry source=osrm points=${points.length}');
      }
      return RouteResult(
        points,
        usesRoads: true,
        distanceMeters: (route['distance'] as num?)?.toDouble(),
        durationSeconds: (route['duration'] as num?)?.round(),
      );
    } catch (_) {
      return null;
    }
  }
}
