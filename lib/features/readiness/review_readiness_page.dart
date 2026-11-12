import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/touring/touring_common.dart';

class ReviewReadinessPage extends StatefulWidget {
  const ReviewReadinessPage({
    super.key,
    required this.touringId,
    required this.groupId,
    this.initialUserId,
  });

  final String touringId;
  final String groupId;
  final String? initialUserId;

  @override
  State<ReviewReadinessPage> createState() => _ReviewReadinessPageState();
}

class _ReviewReadinessPageState extends State<ReviewReadinessPage> {
  List<Map<String, dynamic>> _participants = [];
  List<Map<String, dynamic>> _requirements = [];
  final Map<String, Map<String, dynamic>> _latestSubmissions = {};
  final Set<String> _reviewing = {};
  bool _loading = true;
  String? _error;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _ensureAccess() async {
    if (await groupRole(widget.groupId) != 'panitia') {
      throw StateError('Bukan Panitia');
    }
    await _client
        .from('tourings')
        .select('id')
        .eq('id', widget.touringId)
        .eq('group_id', widget.groupId)
        .single();
  }

  String _key(Object? requirementId, Object? userId) =>
      '${requirementId.toString()}:${userId.toString()}';

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      await _ensureAccess();
      final participants = await _client
          .from('touring_participants')
          .select('user_id, profiles!touring_participants_user_id_fkey(nama)')
          .eq('touring_id', widget.touringId)
          .eq('status', 'confirmed');
      final requirements = await _client
          .from('readiness_requirements')
          .select('id, nama_syarat, tipe, nilai_minimal, created_at')
          .eq('touring_id', widget.touringId)
          .order('created_at');
      final requirementIds = requirements
          .map((row) => row['id'].toString())
          .toList();
      final userIds = participants
          .map((row) => row['user_id'].toString())
          .toList();
      final submissions = requirementIds.isEmpty || userIds.isEmpty
          ? <Map<String, dynamic>>[]
          : await _client
                .from('readiness_submissions')
                .select(
                  'id, requirement_id, user_id, nilai_isian, status, reviewed_by, reviewed_at, created_at',
                )
                .inFilter('requirement_id', requirementIds)
                .inFilter('user_id', userIds)
                .order('created_at', ascending: false);
      final latest = <String, Map<String, dynamic>>{};
      for (final submission in submissions) {
        latest.putIfAbsent(
          _key(submission['requirement_id'], submission['user_id']),
          () => submission,
        );
      }
      if (!mounted) return;
      setState(() {
        _participants = List<Map<String, dynamic>>.from(participants);
        _requirements = List<Map<String, dynamic>>.from(requirements);
        _latestSubmissions
          ..clear()
          ..addAll(latest);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Data review tidak dapat dimuat. Halaman ini hanya untuk Panitia.';
      });
    }
  }

  Future<void> _review(Map<String, dynamic> submission, String status) async {
    final id = submission['id'].toString();
    if (_reviewing.contains(id)) return;
    setState(() => _reviewing.add(id));
    try {
      await _ensureAccess();
      final reviewerId = _client.auth.currentUser?.id;
      if (reviewerId == null) throw StateError('Sesi berakhir');
      final updated = await _client
          .from('readiness_submissions')
          .update({
            'status': status,
            'reviewed_by': reviewerId,
            'reviewed_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', submission['id'])
          .eq('status', 'pending')
          .select('id');
      if (updated.isEmpty) throw StateError('Submission sudah berubah');
      await _load();
    } catch (_) {
      _message('Review gagal disimpan. Muat ulang lalu coba lagi.');
    } finally {
      if (mounted) setState(() => _reviewing.remove(id));
    }
  }

  String _participantName(Map<String, dynamic> participant) {
    final profile = participant['profiles'];
    return profile is Map && profile['nama'] != null
        ? profile['nama'].toString()
        : 'Peserta';
  }

  Color _statusColor(String status) => switch (status) {
    'approved' => Colors.green,
    'rejected' => Colors.red,
    'pending' => Colors.amber.shade700,
    _ => Colors.grey,
  };

  String _statusLabel(String status) => switch (status) {
    'approved' => 'Disetujui',
    'rejected' => 'Ditolak',
    'pending' => 'Menunggu',
    _ => 'Belum mengisi',
  };

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _requirements.length * _participants.length;
    final approved = _latestSubmissions.values
        .where((submission) => submission['status'] == 'approved')
        .length;
    return Scaffold(
      appBar: AppBar(title: const Text('Review Kesiapan')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, textAlign: TextAlign.center),
                  ),
                  TextButton(onPressed: _load, child: const Text('Coba lagi')),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$approved dari $total submission sudah disetujui',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: total == 0 ? 1 : approved / total,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_requirements.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Belum ada syarat kesiapan.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else if (_participants.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Belum ada peserta terkonfirmasi.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    for (final participant in _participants.where(
                      (p) =>
                          widget.initialUserId == null ||
                          p['user_id'] == widget.initialUserId,
                    ))
                      _ParticipantReviewCard(
                        name: _participantName(participant),
                        requirements: _requirements,
                        submissions: {
                          for (final requirement in _requirements)
                            requirement['id'].toString():
                                _latestSubmissions[_key(
                                  requirement['id'],
                                  participant['user_id'],
                                )],
                        },
                        reviewing: _reviewing,
                        statusColor: _statusColor,
                        statusLabel: _statusLabel,
                        onReview: _review,
                      ),
                ],
              ),
            ),
    );
  }
}

class _ParticipantReviewCard extends StatelessWidget {
  const _ParticipantReviewCard({
    required this.name,
    required this.requirements,
    required this.submissions,
    required this.reviewing,
    required this.statusColor,
    required this.statusLabel,
    required this.onReview,
  });

  final String name;
  final List<Map<String, dynamic>> requirements;
  final Map<String, Map<String, dynamic>?> submissions;
  final Set<String> reviewing;
  final Color Function(String) statusColor;
  final String Function(String) statusLabel;
  final Future<void> Function(Map<String, dynamic>, String) onReview;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ExpansionTile(
        initiallyExpanded: true,
        title: Text(name),
        children: [
          for (final requirement in requirements)
            Builder(
              builder: (context) {
                final submission = submissions[requirement['id'].toString()];
                final status = submission?['status']?.toString() ?? 'missing';
                final color = statusColor(status);
                final busy =
                    submission != null &&
                    reviewing.contains(submission['id'].toString());
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              requirement['nama_syarat'].toString(),
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Chip(
                            label: Text(statusLabel(status)),
                            backgroundColor: color.withValues(alpha: 0.15),
                            side: BorderSide(color: color),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      Text(
                        submission == null
                            ? 'Nilai: -'
                            : 'Nilai: ${submission['nilai_isian']}',
                      ),
                      if (status == 'pending')
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              onPressed: busy
                                  ? null
                                  : () => onReview(submission!, 'rejected'),
                              child: const Text('Tolak'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: busy
                                  ? null
                                  : () => onReview(submission!, 'approved'),
                              child: const Text('Setuju'),
                            ),
                          ],
                        ),
                      const Divider(),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
