import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/touring/touring_detail_page.dart';

import 'touring_photos_page.dart';

class RiwayatTouringPage extends StatefulWidget {
  const RiwayatTouringPage({super.key});

  @override
  State<RiwayatTouringPage> createState() => _RiwayatTouringPageState();
}

class _RiwayatTouringPageState extends State<RiwayatTouringPage> {
  bool _loading = true;
  String? _error;
  List<_RiwayatTouring> _items = const [];
  final TextEditingController _searchController = TextEditingController();
  bool _showSearch = false;
  String _query = '';
  _HistoryPeriod _period = _HistoryPeriod.all;

  @override
  void initState() {
    super.initState();
    _loadRiwayat();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_RiwayatTouring> get _filteredItems {
    final now = DateTime.now();
    final query = _query.trim().toLowerCase();
    return _items.where((item) {
      final matchesSearch =
          query.isEmpty || item.name.toLowerCase().contains(query);
      final date = item.date?.toLocal();
      final matchesPeriod = switch (_period) {
        _HistoryPeriod.all => true,
        _HistoryPeriod.month =>
          date != null && date.year == now.year && date.month == now.month,
        _HistoryPeriod.year => date != null && date.year == now.year,
      };
      return matchesSearch && matchesPeriod;
    }).toList();
  }

  void _toggleSearch() {
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _searchController.clear();
        _query = '';
      }
    });
  }

  Future<void> _loadRiwayat() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi pengguna tidak tersedia');

      final rows = await client
          .from('touring_participants')
          .select(
            'touring_id, is_leader, is_sweeper, '
            'tourings!inner(id, group_id, nama_perjalanan, titik_awal, '
            'titik_tujuan, tanggal, status, total_jarak_meter, total_durasi_detik)',
          )
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .eq('tourings.status', 'COMPLETED');

      final touringIds = rows
          .map((row) => row['touring_id']?.toString())
          .whereType<String>()
          .toSet()
          .toList();
      final participantCounts = <String, int>{};

      if (touringIds.isNotEmpty) {
        final participants = await client
            .from('touring_participants')
            .select('touring_id')
            .eq('status', 'confirmed')
            .inFilter('touring_id', touringIds);
        for (final participant in participants) {
          final touringId = participant['touring_id']?.toString();
          if (touringId != null) {
            participantCounts.update(
              touringId,
              (count) => count + 1,
              ifAbsent: () => 1,
            );
          }
        }
      }

      final items = <_RiwayatTouring>[];
      for (final row in rows) {
        final touring = row['tourings'];
        if (touring is! Map<String, dynamic>) continue;
        final id = touring['id']?.toString();
        final groupId = touring['group_id']?.toString();
        if (id == null || groupId == null) continue;
        items.add(
          _RiwayatTouring(
            id: id,
            groupId: groupId,
            name: touring['nama_perjalanan']?.toString() ?? 'Touring',
            start: touring['titik_awal']?.toString() ?? '-',
            destination: touring['titik_tujuan']?.toString() ?? '-',
            date: DateTime.tryParse(touring['tanggal']?.toString() ?? ''),
            role: row['is_leader'] == true
                ? 'Leader'
                : row['is_sweeper'] == true
                ? 'Sweeper'
                : 'Anggota',
            participantCount: participantCounts[id] ?? 0,
            distanceMeters: (touring['total_jarak_meter'] as num?)?.toDouble(),
            durationSeconds: (touring['total_durasi_detik'] as num?)?.round(),
          ),
        );
      }
      items.sort((a, b) => _sortDate(b.date).compareTo(_sortDate(a.date)));

      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat riwayat touring. Silakan coba lagi.';
      });
    }
  }

  Future<void> _openDetail(_RiwayatTouring item) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TouringDetailPage(
          touringId: item.id,
          groupId: item.groupId,
          readOnly: true,
        ),
      ),
    );
  }

  void _openPhotos(_RiwayatTouring item) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TouringPhotosPage(touringId: item.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filteredItems = _filteredItems;
    return Scaffold(
      appBar: AppBar(
        title: _showSearch
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Cari nama perjalanan...',
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _query = value),
              )
            : const Text('Riwayat Touring'),
        actions: [
          IconButton(
            tooltip: _showSearch ? 'Tutup pencarian' : 'Cari riwayat',
            onPressed: _toggleSearch,
            icon: Icon(_showSearch ? Icons.close : Icons.search),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _ErrorView(message: _error!, onRetry: _loadRiwayat)
          : Column(
              children: [
                SizedBox(
                  height: 58,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    children: [
                      _periodChip('Semua Waktu', _HistoryPeriod.all),
                      _periodChip('Bulan Ini', _HistoryPeriod.month),
                      _periodChip('Tahun Ini', _HistoryPeriod.year),
                    ],
                  ),
                ),
                Expanded(
                  child: filteredItems.isEmpty
                      ? Center(
                          child: Text(
                            _items.isEmpty
                                ? 'Belum ada riwayat touring'
                                : 'Riwayat touring tidak ditemukan',
                          ),
                        )
                      : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              itemCount: filteredItems.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final item = filteredItems[index];
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(16),
                    leading: Icon(
                      Icons.route_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: Text(item.name),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${item.start} → ${item.destination}'),
                          const SizedBox(height: 4),
                          Text('Tanggal: ${_formatDate(item.date)}'),
                          if (item.distanceMeters == null ||
                              item.durationSeconds == null)
                            const Text('Rute belum ditentukan')
                          else
                            Text(
                              'Jarak: ${(item.distanceMeters! / 1000).toStringAsFixed(1)} km • '
                              'Estimasi: ${_formatDuration(item.durationSeconds!)}',
                            ),
                          Text(
                            'Peran: ${item.role} • '
                            '${item.participantCount} peserta',
                          ),
                        ],
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: 'Upload Foto & Ekspor PDF',
                      onPressed: () => _openPhotos(item),
                      icon: const Icon(Icons.photo_library_outlined),
                    ),
                    onTap: () => _openDetail(item),
                  ),
                );
              },
                        ),
                ),
              ],
            ),
    );
  }

  Widget _periodChip(String label, _HistoryPeriod period) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: FilterChip(
      label: Text(label),
      selected: _period == period,
      onSelected: (_) => setState(() => _period = period),
    ),
  );
}

enum _HistoryPeriod { all, month, year }

class _RiwayatTouring {
  const _RiwayatTouring({
    required this.id,
    required this.groupId,
    required this.name,
    required this.start,
    required this.destination,
    required this.date,
    required this.role,
    required this.participantCount,
    required this.distanceMeters,
    required this.durationSeconds,
  });

  final String id;
  final String groupId;
  final String name;
  final String start;
  final String destination;
  final DateTime? date;
  final String role;
  final int participantCount;
  final double? distanceMeters;
  final int? durationSeconds;
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Coba lagi')),
          ],
        ),
      ),
    );
  }
}

int _sortDate(DateTime? date) => date?.millisecondsSinceEpoch ?? 0;

String _formatDate(DateTime? date) {
  if (date == null) return '-';
  final local = date.toLocal();
  return '${local.day.toString().padLeft(2, '0')}/'
      '${local.month.toString().padLeft(2, '0')}/${local.year}';
}

String _formatDuration(int seconds) {
  final totalMinutes = (seconds / 60).round();
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours == 0) return '$minutes menit';
  if (minutes == 0) return '$hours jam';
  return '$hours jam $minutes menit';
}
