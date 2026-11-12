import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/groups/group_list_page.dart';
import 'package:liverride/features/live_tracking/live_tracking_map_page.dart';
import 'package:liverride/features/profile/home_page.dart';
import 'package:liverride/features/profile/settings_page.dart';
import 'package:liverride/features/touring/touring_detail_page.dart';

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _currentIndex = 0;
  final _mapTabKey = GlobalKey<_ActiveTouringMapPageState>();
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _pages = [
      const HomePage(),
      const GroupListPage(),
      _ActiveTouringMapPage(key: _mapTabKey),
      const SettingsPage(),
    ];
  }

  void _selectTab(int index) {
    setState(() => _currentIndex = index);
    if (index == 2) {
      _mapTabKey.currentState?.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          for (var index = 0; index < _pages.length; index++)
            index == 2 && _currentIndex != 2
                ? const SizedBox.shrink()
                : _pages[index],
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: _selectTab,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home_outlined),
            activeIcon: Icon(Icons.home_outlined),
            label: 'Beranda',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.groups_outlined),
            activeIcon: Icon(Icons.groups_outlined),
            label: 'Grup',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.location_on_outlined),
            activeIcon: Icon(Icons.location_on_outlined),
            label: 'Peta',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.person_outline),
            activeIcon: Icon(Icons.person_outline),
            label: 'Profil',
          ),
        ],
      ),
    );
  }
}

class _ActiveTouringMapPage extends StatefulWidget {
  const _ActiveTouringMapPage({super.key});

  @override
  State<_ActiveTouringMapPage> createState() => _ActiveTouringMapPageState();
}

class _ActiveTouringMapPageState extends State<_ActiveTouringMapPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _tourings = const [];
  int _refreshVersion = 0;
  bool _openingSummary = false;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    if (!mounted) return;
    final version = ++_refreshVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi pengguna telah berakhir.');
      final rows = await _client
          .from('touring_participants')
          .select(
            'touring_id, tourings!inner(id, group_id, nama_perjalanan, status, titik_awal, titik_tujuan, tanggal)',
          )
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .eq('tourings.status', 'RUNNING');

      final byId = <String, Map<String, dynamic>>{};
      for (final row in rows) {
        final touring = row['tourings'];
        if (touring is! Map) continue;
        final data = Map<String, dynamic>.from(touring);
        final id = data['id']?.toString();
        final groupId = data['group_id']?.toString();
        if (id == null || groupId == null) continue;
        byId[id] = data;
      }
      if (!mounted || version != _refreshVersion) return;
      setState(() {
        _tourings = byId.values.toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || version != _refreshVersion) return;
      setState(() {
        _loading = false;
        _error = 'Touring aktif tidak dapat diperiksa. Periksa koneksi lalu coba lagi.';
      });
    }
  }

  Future<void> _openTouring(Map<String, dynamic> touring) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LiveTrackingMapPage(
          touringId: touring['id'].toString(),
          groupId: touring['group_id'].toString(),
        ),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> _openSummary(Map<String, dynamic> touring) async {
    if (!mounted || _openingSummary) return;
    _openingSummary = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TouringDetailPage(
            touringId: touring['id'].toString(),
            groupId: touring['group_id'].toString(),
            readOnly: true,
          ),
        ),
      );
    } finally {
      _openingSummary = false;
      if (mounted) await refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Peta')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Peta')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 56),
                const SizedBox(height: 16),
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Coba Lagi'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_tourings.length == 1) {
      final touring = _tourings.single;
      return LiveTrackingMapPage(
        key: ValueKey<String>(touring['id'].toString()),
        touringId: touring['id'].toString(),
        groupId: touring['group_id'].toString(),
        embedded: true,
        onTouringEnded: () => _openSummary(touring),
      );
    }
    if (_tourings.length > 1) {
      return Scaffold(
        appBar: AppBar(title: const Text('Peta')),
        body: RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Pilih Touring Aktif',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              const Text('Anda sedang mengikuti lebih dari satu touring.'),
              const SizedBox(height: 16),
              for (final touring in _tourings)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    onTap: () => _openTouring(touring),
                    leading: const Icon(Icons.route_outlined),
                    title: Text(
                      touring['nama_perjalanan']?.toString() ?? 'Touring',
                    ),
                    subtitle: Text(
                      '${touring['titik_awal'] ?? '-'} → ${touring['titik_tujuan'] ?? '-'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Peta')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.location_on_outlined, size: 64, color: colors.primary),
              const SizedBox(height: 16),
              Text(
                'Belum ada touring aktif',
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Peta perjalanan akan tampil saat touring dimulai.',
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
