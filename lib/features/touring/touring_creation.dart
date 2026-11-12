import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Remembers the created record so a failed finalization can be retried
/// without creating another touring or overwriting participant roles.
class TouringCreation {
  String? touringId;

  Future<String> save({
    required SupabaseClient client,
    required String groupId,
    required Map<String, dynamic> information,
    required LatLng start,
    required LatLng destination,
  }) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) throw StateError('Sesi berakhir');
    final membership = await client
        .from('group_members')
        .select('role')
        .eq('group_id', groupId)
        .eq('user_id', userId)
        .eq('status', 'approved')
        .maybeSingle();
    if (membership?['role'] != 'ketua') {
      throw StateError('Hanya Ketua yang bisa membuat touring.');
    }
    if (touringId == null) {
      final row = await client
          .from('tourings')
          .insert({
            ...information,
            'group_id': groupId,
            'created_by': userId,
            'status': 'OPEN',
          })
          .select('id')
          .single();
      touringId = row['id'].toString();
    }
    final id = touringId!;
    final owner = await client
        .from('touring_participants')
        .select('id')
        .eq('touring_id', id)
        .eq('user_id', userId)
        .maybeSingle();
    if (owner == null) {
      await client.from('touring_participants').insert({
        'touring_id': id,
        'user_id': userId,
        'status': 'confirmed',
        'is_leader': true,
      });
    }
    final points = await client
        .from('checkpoints')
        .select('id')
        .eq('touring_id', id);
    if (points.isEmpty) {
      await client.from('checkpoints').insert([
        {
          'touring_id': id,
          'nama_titik': information['titik_awal'],
          'tipe': 'waypoint',
          'urutan': 1,
          'latitude': start.latitude,
          'longitude': start.longitude,
        },
        {
          'touring_id': id,
          'nama_titik': information['titik_tujuan'],
          'tipe': 'tujuan',
          'urutan': 2,
          'latitude': destination.latitude,
          'longitude': destination.longitude,
        },
      ]);
    } else if (points.length < 2) {
      throw StateError('Lengkapi rute dari halaman Persiapan.');
    }
    return id;
  }
}
