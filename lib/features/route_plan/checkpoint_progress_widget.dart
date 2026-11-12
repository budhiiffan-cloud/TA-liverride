import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CheckpointProgressWidget extends StatefulWidget {
  const CheckpointProgressWidget({super.key, required this.touringId});
  final String touringId;

  @override
  State<CheckpointProgressWidget> createState() =>
      _CheckpointProgressWidgetState();
}

class _CheckpointProgressWidgetState extends State<CheckpointProgressWidget> {
  late Future<List<_ProgressRow>> _summary;

  @override
  void initState() {
    super.initState();
    _summary = _load();
  }

  void _refresh() {
    final future = _load();
    setState(() {
      _summary = future;
    });
  }

  Future<List<_ProgressRow>> _load() async {
    final client = Supabase.instance.client;
    final checkpoints = await client
        .from('checkpoints')
        .select('id, nama_titik, urutan')
        .eq('touring_id', widget.touringId)
        .order('urutan', ascending: true);
    if (checkpoints.isEmpty) return [];
    final participants = await client
        .from('touring_participants')
        .select('user_id')
        .eq('touring_id', widget.touringId)
        .eq('status', 'confirmed');
    final userIds = participants
        .map((row) => row['user_id'].toString())
        .toSet();
    final checkpointIds = checkpoints
        .map((row) => row['id'].toString())
        .toList();
    final progress = await client
        .from('checkpoint_progress')
        .select('checkpoint_id, user_id')
        .inFilter('checkpoint_id', checkpointIds)
        .eq('status', 'tiba');
    return checkpoints.map((checkpoint) {
      final id = checkpoint['id'].toString();
      final count = progress
          .where(
            (row) =>
                row['checkpoint_id'].toString() == id &&
                userIds.contains(row['user_id'].toString()),
          )
          .length;
      return _ProgressRow(
        checkpoint['nama_titik']?.toString() ?? 'Checkpoint',
        count,
        userIds.length,
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_ProgressRow>>(
    future: _summary,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return TextButton(
          onPressed: _refresh,
          child: const Text('Gagal memuat progres checkpoint. Coba lagi'),
        );
      }
      final rows = snapshot.data ?? [];
      if (rows.isEmpty) return const Text('Belum ada checkpoint.');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Spacer(),
              IconButton(
                tooltip: 'Muat ulang progres',
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          row.name,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${row.arrived}/${row.total}',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  LinearProgressIndicator(
                    value: row.total == 0 ? 0 : row.arrived / row.total,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${row.arrived}/${row.total} peserta sudah tiba',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _ProgressRow {
  const _ProgressRow(this.name, this.arrived, this.total);
  final String name;
  final int arrived;
  final int total;
}
