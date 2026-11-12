import 'package:supabase_flutter/supabase_flutter.dart';

/// Insert an optional stop before the destination. Descending shifts avoid
/// order collisions; an interrupted shift leaves gaps, not a changed route.
Future<void> insertTouringStop({
  required SupabaseClient client,
  required String touringId,
  required String groupId,
  required Map<String, dynamic> values,
}) async {
  final userId = client.auth.currentUser?.id;
  if (userId == null) throw StateError('Sesi berakhir');
  final member = await client
      .from('group_members')
      .select('role')
      .eq('group_id', groupId)
      .eq('user_id', userId)
      .eq('status', 'approved')
      .maybeSingle();
  if (member?['role'] != 'ketua') throw StateError('Akses ditolak');
  final touring = await client
      .from('tourings')
      .select('status')
      .eq('id', touringId)
      .eq('group_id', groupId)
      .single();
  if (touring['status'] != 'OPEN') {
    throw StateError('Rute hanya dapat diubah sebelum touring dimulai.');
  }
  final points = await client
      .from('checkpoints')
      .select('id, tipe, urutan')
      .eq('touring_id', touringId)
      .order('urutan', ascending: false);
  final destination = points.where((p) => p['tipe'] == 'tujuan').firstOrNull;
  if (destination == null) {
    throw StateError('Titik tujuan belum tersedia. Muat ulang rute.');
  }
  final order = (destination['urutan'] as num).toInt();
  for (final point in points.where((p) => (p['urutan'] as num) >= order)) {
    final changed = await client
        .from('checkpoints')
        .update({'urutan': (point['urutan'] as num).toInt() + 1})
        .eq('id', point['id'])
        .eq('touring_id', touringId)
        .eq('urutan', point['urutan'])
        .select('id');
    if (changed.isEmpty) {
      throw StateError('Urutan rute berubah. Muat ulang lalu coba lagi.');
    }
  }
  await client.from('checkpoints').insert({
    ...values,
    'touring_id': touringId,
    'urutan': order,
  });
}
