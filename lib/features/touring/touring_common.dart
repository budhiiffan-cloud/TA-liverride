import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<String?> groupRole(String groupId) async {
  final client = Supabase.instance.client;
  final userId = client.auth.currentUser?.id;
  if (userId == null) return null;
  final row = await client
      .from('group_members')
      .select('role')
      .eq('group_id', groupId)
      .eq('user_id', userId)
      .eq('status', 'approved')
      .maybeSingle();
  return row?['role']?.toString();
}

Future<int> confirmedCount(String touringId) async {
  final rows = await Supabase.instance.client
      .from('touring_participants')
      .select('id')
      .eq('touring_id', touringId)
      .eq('status', 'confirmed');
  return rows.length;
}

String touringDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String touringStatusLabel(String status) => switch (status) {
  'OPEN' => 'Dibuka',
  'RUNNING' => 'Berlangsung',
  'COMPLETED' => 'Selesai',
  'CANCELLED' => 'Dibatalkan',
  _ => status,
};

class TouringStatusBadge extends StatelessWidget {
  const TouringStatusBadge({super.key, required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'OPEN' => Colors.green,
      'RUNNING' => Colors.blue,
      'CANCELLED' => Colors.red,
      _ => Colors.grey,
    };
    return Chip(
      label: Text(touringStatusLabel(status)),
      backgroundColor: color.withValues(alpha: 0.15),
      side: BorderSide(color: color),
      visualDensity: VisualDensity.compact,
    );
  }
}
