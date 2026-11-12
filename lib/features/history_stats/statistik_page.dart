import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StatistikPage extends StatefulWidget {
  const StatistikPage({super.key});

  @override
  State<StatistikPage> createState() => _StatistikPageState();
}

class _StatistikPageState extends State<StatistikPage> {
  bool _loading = true;
  String? _error;
  _Statistik _statistics = const _Statistik.empty();

  @override
  void initState() {
    super.initState();
    _loadStatistics();
  }

  Future<void> _loadStatistics() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi pengguna tidak tersedia');

      final results = await Future.wait([
        client
            .from('touring_participants')
            .select(
              'touring_id, is_leader, is_sweeper, '
              'tourings!inner(nama_perjalanan, tanggal, status)',
            )
            .eq('user_id', userId)
            .eq('status', 'confirmed')
            .eq('tourings.status', 'COMPLETED'),
        client.from('group_members').select('group_id').eq('user_id', userId),
      ]);

      final participations = results[0];
      final memberships = results[1];
      final highlights = <_TouringHighlight>[];
      var leaderCount = 0;
      var sweeperCount = 0;

      for (final row in participations) {
        if (row['is_leader'] == true) leaderCount++;
        if (row['is_sweeper'] == true) sweeperCount++;
        final touring = row['tourings'];
        if (touring is Map<String, dynamic>) {
          highlights.add(
            _TouringHighlight(
              name: touring['nama_perjalanan']?.toString() ?? 'Touring',
              date: DateTime.tryParse(touring['tanggal']?.toString() ?? ''),
            ),
          );
        }
      }
      highlights.sort((a, b) => _sortDate(b.date).compareTo(_sortDate(a.date)));

      final groupCount = memberships
          .map((row) => row['group_id']?.toString())
          .whereType<String>()
          .toSet()
          .length;

      if (!mounted) return;
      setState(() {
        _statistics = _Statistik(
          totalTouring: participations.length,
          leaderCount: leaderCount,
          sweeperCount: sweeperCount,
          groupCount: groupCount,
          highlights: highlights.take(3).toList(),
        );
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat statistik. Silakan coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Statistik')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _ErrorView(message: _error!, onRetry: _loadStatistics)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.35,
                  children: [
                    _SummaryCard(
                      value: _statistics.totalTouring,
                      label: 'Touring selesai',
                      icon: Icons.flag_outlined,
                    ),
                    _SummaryCard(
                      value: _statistics.leaderCount,
                      label: 'Sebagai Leader',
                      icon: Icons.stars_outlined,
                    ),
                    _SummaryCard(
                      value: _statistics.sweeperCount,
                      label: 'Sebagai Sweeper',
                      icon: Icons.shield_outlined,
                    ),
                    _SummaryCard(
                      value: _statistics.groupCount,
                      label: 'Grup diikuti',
                      icon: Icons.groups_outlined,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  'Touring Terakhir',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (_statistics.highlights.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('Belum ada touring yang selesai.'),
                    ),
                  )
                else
                  Card(
                    child: Column(
                      children: [
                        for (
                          var index = 0;
                          index < _statistics.highlights.length;
                          index++
                        ) ...[
                          ListTile(
                            leading: Icon(
                              Icons.route_outlined,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            title: Text(_statistics.highlights[index].name),
                            subtitle: Text(
                              _formatDate(_statistics.highlights[index].date),
                            ),
                          ),
                          if (index < _statistics.highlights.length - 1)
                            const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.value,
    required this.label,
    required this.icon,
  });

  final int value;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: colors.primary),
            const SizedBox(height: 6),
            Text(
              '$value',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colors.primary,
              ),
            ),
            Text(label, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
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

class _Statistik {
  const _Statistik({
    required this.totalTouring,
    required this.leaderCount,
    required this.sweeperCount,
    required this.groupCount,
    required this.highlights,
  });

  const _Statistik.empty()
    : totalTouring = 0,
      leaderCount = 0,
      sweeperCount = 0,
      groupCount = 0,
      highlights = const [];

  final int totalTouring;
  final int leaderCount;
  final int sweeperCount;
  final int groupCount;
  final List<_TouringHighlight> highlights;
}

class _TouringHighlight {
  const _TouringHighlight({required this.name, required this.date});

  final String name;
  final DateTime? date;
}

int _sortDate(DateTime? date) => date?.millisecondsSinceEpoch ?? 0;

String _formatDate(DateTime? date) {
  if (date == null) return '-';
  final local = date.toLocal();
  return '${local.day.toString().padLeft(2, '0')}/'
      '${local.month.toString().padLeft(2, '0')}/${local.year}';
}
