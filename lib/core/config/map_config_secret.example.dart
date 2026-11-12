class MapConfigSecret {
  const MapConfigSecret._();

  // Salin berkas ini menjadi map_config_secret.dart lalu isi key ORS lokal.
  // Alternatif: gunakan String.fromEnvironment('ORS_API_KEY') saat build.
  static const openRouteServiceApiKey = String.fromEnvironment('ORS_API_KEY');
}
