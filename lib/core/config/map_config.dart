import 'map_config_secret.dart';

class MapConfig {
  const MapConfig._();

  static const styleUrl = 'https://tiles.openfreemap.org/styles/liberty';
  static const openRouteServiceUrl =
      'https://api.openrouteservice.org/v2/directions/driving-car/geojson';
  static const osrmUrl = 'https://router.project-osrm.org/route/v1/driving';

  static const openRouteServiceApiKey = MapConfigSecret.openRouteServiceApiKey;
  static const orsApiKey = openRouteServiceApiKey;
}
