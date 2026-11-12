import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'route_map_view.dart';
import 'route_service.dart';
import 'package:liverride/features/touring/touring_common.dart';

class TouringMapPage extends StatefulWidget {
  const TouringMapPage({
    super.key,
    required this.touringId,
    required this.groupId,
  });
  final String touringId;
  final String groupId;

  @override
  State<TouringMapPage> createState() => _TouringMapPageState();
}

class _TouringMapPageState extends State<TouringMapPage> {
  final _routeService = const RouteService();
  List<Map<String, dynamic>> _checkpoints = [];
  Set<String> _arrived = {};
  List<LatLng> _route = [];
  String _routeKey = '';
  bool _usesRoads = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  int _loadVersion = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final version = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (await groupRole(widget.groupId) == null) {
        throw StateError('Bukan anggota grup');
      }
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final checkpoints = await client
          .from('checkpoints')
          .select('id, nama_titik, tipe, urutan, latitude, longitude')
          .eq('touring_id', widget.touringId)
          .order('urutan', ascending: true);
      final key = checkpoints
          .map(
            (point) =>
                '${point['id']}:${point['urutan']}:${point['latitude']}:${point['longitude']}',
          )
          .join('|');
      var route = _route;
      var usesRoads = _usesRoads;
      if (key != _routeKey) {
        final points = checkpoints
            .map(
              (point) => LatLng(
                (point['latitude'] as num).toDouble(),
                (point['longitude'] as num).toDouble(),
              ),
            )
            .toList();
        final result = await _routeService.routeFor(points);
        route = result.coordinates;
        usesRoads = result.usesRoads;
      }
      final progress = await client
          .from('checkpoint_progress')
          .select('checkpoint_id')
          .eq('user_id', userId)
          .eq('status', 'tiba');
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _checkpoints = checkpoints;
        _route = route;
        _routeKey = key;
        _usesRoads = usesRoads;
        _arrived = progress
            .map((row) => row['checkpoint_id'].toString())
            .toSet();
        _loading = false;
      });
    } catch (_) {
      if (mounted && version == _loadVersion) {
        setState(() {
          _error = 'Gagal memuat peta dan checkpoint. Silakan coba lagi.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _arrive(String checkpointId) async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    setState(() {
      _saving = true;
    });
    try {
      final existing = await client
          .from('checkpoint_progress')
          .select('id')
          .eq('checkpoint_id', checkpointId)
          .eq('user_id', userId)
          .maybeSingle();
      final data = {
        'status': 'tiba',
        'waktu_tiba': DateTime.now().toUtc().toIso8601String(),
      };
      if (existing == null) {
        await client.from('checkpoint_progress').insert({
          ...data,
          'checkpoint_id': checkpointId,
          'user_id': userId,
        });
      } else {
        await client
            .from('checkpoint_progress')
            .update(data)
            .eq('id', existing['id'])
            .eq('user_id', userId);
      }
      if (!mounted) return;
      setState(() {
        _arrived = {..._arrived, checkpointId};
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kedatangan berhasil dicatat.')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal mencatat kedatangan. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _checkpoints
        .where((point) => _arrived.contains(point['id'].toString()))
        .length;
    return Scaffold(
      appBar: AppBar(title: const Text('Peta Touring')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!),
                  TextButton(
                    onPressed: _reload,
                    child: const Text('Coba lagi'),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Expanded(
                  flex: 3,
                  child: RouteMapView(checkpoints: _checkpoints, route: _route),
                ),
                if (_checkpoints.length >= 2 && !_usesRoads)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                      'Rute jalan tidak tersedia. Garis sementara menghubungkan checkpoint secara langsung.',
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text('$count/${_checkpoints.length} checkpoint tercapai'),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: _checkpoints.isEmpty
                            ? 0
                            : count / _checkpoints.length,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: _checkpoints.isEmpty
                      ? const Center(child: Text('Belum ada checkpoint.'))
                      : RefreshIndicator(
                          onRefresh: _reload,
                          child: ListView.builder(
                            padding: const EdgeInsets.all(8),
                            itemCount: _checkpoints.length,
                            itemBuilder: (context, index) {
                              final point = _checkpoints[index];
                              final id = point['id'].toString();
                              final arrived = _arrived.contains(id);
                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  leading: CircleAvatar(
                                    child: Text('${point['urutan']}'),
                                  ),
                                  title: Text(
                                    point['nama_titik']?.toString() ??
                                        'Checkpoint',
                                  ),
                                  subtitle: Text(
                                    arrived ? 'Sudah tiba' : 'Belum tiba',
                                  ),
                                  trailing: arrived
                                      ? const Icon(
                                          Icons.check_circle_outline,
                                          color: Colors.green,
                                        )
                                      : TextButton(
                                          onPressed: _saving
                                              ? null
                                              : () => _arrive(id),
                                          child: const Text('Saya Sudah Tiba'),
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
    );
  }
}
