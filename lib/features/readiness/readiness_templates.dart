import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ReadinessTemplates {
  static String _key(String userId) => 'readiness_templates_v1_$userId';
  static Future<List<Map<String, dynamic>>> load(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(userId));
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static List<Map<String, dynamic>> values(Iterable<dynamic> requirements) => [
    for (final item in requirements)
      if (item is Map &&
          item['nama_syarat'] is String &&
          ['boolean', 'teks', 'nominal'].contains(item['tipe']))
        {
          'nama_syarat': item['nama_syarat'],
          'deskripsi': item['deskripsi'],
          'tipe': item['tipe'],
          'nilai_minimal': item['nilai_minimal'],
        },
  ];

  static Future<void> save(
    String userId,
    String name,
    List<Map<String, dynamic>> requirements,
  ) async {
    final rows = await load(userId);
    rows.removeWhere(
      (row) =>
          row['name'].toString().toLowerCase() == name.trim().toLowerCase(),
    );
    rows.add({'name': name.trim(), 'requirements': values(requirements)});
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key(userId), jsonEncode(rows))) {
      throw StateError('Template tidak tersimpan');
    }
  }
}
