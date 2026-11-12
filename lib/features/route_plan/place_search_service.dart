import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/config/map_config.dart';

class PlaceResult {
  const PlaceResult(this.label, this.point);
  final String label;
  final LatLng point;
}

class PlaceSearchService {
  const PlaceSearchService({this.client, this.apiKey});
  final http.Client? client;
  final String? apiKey;

  Future<List<PlaceResult>> search(String query, {LatLng? focus}) async {
    if (query.trim().length < 3) return [];
    final key = apiKey ?? MapConfig.orsApiKey;
    if (key.isEmpty) throw StateError('Pencarian lokasi belum dikonfigurasi.');
    final owned = client == null ? http.Client() : null;
    try {
      final response = await (client ?? owned!)
          .get(
            Uri.https('api.openrouteservice.org', '/geocode/search', {
              'text': query.trim(),
              'size': '8',
              'boundary.country': 'IDN',
              if (focus != null) 'focus.point.lat': '${focus.latitude}',
              if (focus != null) 'focus.point.lon': '${focus.longitude}',
            }),
            headers: {'Authorization': key, 'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw StateError('Pencarian lokasi tidak tersedia. Coba lagi nanti.');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final results = <PlaceResult>[];
      for (final feature in (data['features'] as List? ?? [])) {
        final coordinates = feature['geometry']?['coordinates'];
        final label = feature['properties']?['label'];
        if (coordinates is! List ||
            coordinates.length < 2 ||
            label is! String ||
            label.trim().isEmpty) {
          continue;
        }
        final lon = coordinates[0];
        final lat = coordinates[1];
        if (lat is! num ||
            lon is! num ||
            !lat.isFinite ||
            !lon.isFinite ||
            lat.abs() > 90 ||
            lon.abs() > 180) {
          continue;
        }
        results.add(PlaceResult(label, LatLng(lat.toDouble(), lon.toDouble())));
      }
      return results;
    } finally {
      owned?.close();
    }
  }
}
