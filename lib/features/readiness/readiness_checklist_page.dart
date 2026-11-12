import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ReadinessChecklistPage extends StatefulWidget {
  const ReadinessChecklistPage({super.key, required this.touringId});

  final String touringId;

  @override
  State<ReadinessChecklistPage> createState() => _ReadinessChecklistPageState();
}

class _ReadinessChecklistPageState extends State<ReadinessChecklistPage> {
  List<Map<String, dynamic>> _requirements = [];
  final Map<String, Map<String, dynamic>> _submissions = {};
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, bool> _booleanValues = {};
  final Set<String> _saving = {};
  bool _loading = true;
  String? _error;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final participant = await _client
          .from('touring_participants')
          .select('id')
          .eq('touring_id', widget.touringId)
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .maybeSingle();
      if (participant == null) throw StateError('Bukan peserta');

      final requirements = await _client
          .from('readiness_requirements')
          .select('id, nama_syarat, deskripsi, tipe, nilai_minimal, created_at')
          .eq('touring_id', widget.touringId)
          .order('created_at');
      final requirementIds = requirements
          .map((row) => row['id'].toString())
          .toList();
      final submissions = requirementIds.isEmpty
          ? <Map<String, dynamic>>[]
          : await _client
                .from('readiness_submissions')
                .select(
                  'id, requirement_id, nilai_isian, status, reviewed_at, created_at',
                )
                .eq('user_id', userId)
                .inFilter('requirement_id', requirementIds)
                .order('created_at', ascending: false);

      final latest = <String, Map<String, dynamic>>{};
      for (final row in submissions) {
        latest.putIfAbsent(row['requirement_id'].toString(), () => row);
      }
      if (!mounted) return;
      for (final controller in _controllers.values) {
        controller.dispose();
      }
      _controllers.clear();
      _booleanValues.clear();
      for (final requirement in requirements) {
        final id = requirement['id'].toString();
        final value = latest[id]?['nilai_isian']?.toString() ?? '';
        if (requirement['tipe'] == 'boolean') {
          _booleanValues[id] = value == 'true';
        } else {
          _controllers[id] = TextEditingController(text: value);
        }
      }
      setState(() {
        _requirements = List<Map<String, dynamic>>.from(requirements);
        _submissions
          ..clear()
          ..addAll(latest);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Checklist tidak dapat dimuat. Fitur ini hanya untuk peserta terkonfirmasi.';
      });
    }
  }

  Future<void> _submit(Map<String, dynamic> requirement) async {
    final id = requirement['id'].toString();
    final type = requirement['tipe'].toString();
    final existing = _submissions[id];
    if (_saving.contains(id) || existing?['status'] == 'approved') return;

    final value = type == 'boolean'
        ? (_booleanValues[id] ?? false).toString()
        : _controllers[id]!.text.trim();
    if (type != 'boolean' && value.isEmpty) {
      _message('Isi jawaban terlebih dahulu.');
      return;
    }
    if (type == 'nominal') {
      final amount = num.tryParse(value);
      if (amount == null) {
        _message('Nilai nominal harus berupa angka.');
        return;
      }
      final minimum = requirement['nilai_minimal'] as num?;
      if (minimum != null && amount < minimum) {
        final continueSubmit = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Nilai di bawah minimal'),
            content: Text(
              'Nilai minimal adalah $minimum. Jawaban tetap dapat dikirim untuk ditinjau Panitia.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Perbaiki'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Tetap kirim'),
              ),
            ],
          ),
        );
        if (continueSubmit != true || !mounted) return;
      }
    }

    setState(() => _saving.add(id));
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      await _client.from('readiness_submissions').upsert({
        'requirement_id': requirement['id'],
        'user_id': userId,
        'nilai_isian': value,
        'status': 'pending',
        'reviewed_by': null,
        'reviewed_at': null,
      }, onConflict: 'requirement_id,user_id');
      _message('Jawaban berhasil dikirim untuk ditinjau.');
      await _load();
    } catch (error) {
      _message('Jawaban gagal dikirim: $error');
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Color _statusColor(String status) => switch (status) {
    'approved' => Colors.green,
    'rejected' => Colors.red,
    'missing' => Colors.grey,
    _ => Colors.amber.shade700,
  };

  String _statusLabel(String status) => switch (status) {
    'approved' => 'Disetujui',
    'rejected' => 'Ditolak',
    'missing' => 'Belum dikirim',
    _ => 'Menunggu',
  };

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Checklist Kesiapan')),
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
          : _requirements.isEmpty
          ? const Center(
              child: Text('Tidak ada syarat kesiapan untuk touring ini.'),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _requirements.length,
                itemBuilder: (context, index) {
                  final requirement = _requirements[index];
                  final id = requirement['id'].toString();
                  final type = requirement['tipe'].toString();
                  final submission = _submissions[id];
                  final status = submission?['status']?.toString();
                  final displayStatus = status ?? 'missing';
                  final approved = status == 'approved';
                  final busy = _saving.contains(id);
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  requirement['nama_syarat'].toString(),
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ),
                              Chip(
                                label: Text(_statusLabel(displayStatus)),
                                backgroundColor: _statusColor(displayStatus)
                                    .withValues(alpha: 0.15),
                                side: BorderSide(
                                  color: _statusColor(displayStatus),
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                          if (requirement['deskripsi'] != null)
                            Text(requirement['deskripsi'].toString()),
                          if (type == 'nominal')
                            Text('Minimal: ${requirement['nilai_minimal']}'),
                          const SizedBox(height: 8),
                          if (type == 'boolean')
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                (_booleanValues[id] ?? false)
                                    ? 'Sudah siap'
                                    : 'Belum siap',
                              ),
                              value: _booleanValues[id] ?? false,
                              onChanged: approved
                                  ? null
                                  : (value) => setState(
                                      () => _booleanValues[id] = value,
                                    ),
                            )
                          else
                            TextField(
                              controller: _controllers[id],
                              enabled: !approved,
                              keyboardType: type == 'nominal'
                                  ? const TextInputType.numberWithOptions(
                                      decimal: true,
                                    )
                                  : TextInputType.text,
                              decoration: InputDecoration(
                                labelText: type == 'nominal'
                                    ? 'Nilai nominal'
                                    : 'Jawaban',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton(
                              onPressed: busy || approved
                                  ? null
                                  : () => _submit(requirement),
                              child: Text(
                                status == null
                                    ? 'Kirim'
                                    : status == 'rejected'
                                    ? 'Kirim ulang'
                                    : 'Perbarui jawaban',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
