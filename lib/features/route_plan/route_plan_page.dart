import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/core/navigation/navigation_observer.dart';
import 'package:liverride/features/touring/touring_common.dart';

import 'add_checkpoint_form_page.dart';
import 'route_map_view.dart';
import 'route_service.dart';

class RoutePlanPage extends StatefulWidget {
  const RoutePlanPage({
    super.key,
    required this.touringId,
    required this.groupId,
  });
  final String touringId;
  final String groupId;

  @override
  State<RoutePlanPage> createState() => _RoutePlanPageState();
}

class _RoutePlanPageState extends State<RoutePlanPage> with RouteAware {
  final _routeService = const RouteService();
  List<Map<String, dynamic>> _checkpoints = [];
  List<LatLng> _route = [];
  String _routeKey = '';
  bool _usesRoads = false;
  bool _loading = true;
  bool _saving = false;
  bool _openingPage = false;
  String? _error;
  int _loadVersion = 0;
  MapLibreMapController? _mapController;
  PageRoute<dynamic>? _observedRoute;
  bool _isRouteVisible = true;

  Future<void> _handleMapTap(LatLng coordinates) async {
    await _openCheckpointForm(location: coordinates);
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _observedRoute) {
      if (_observedRoute != null) appRouteObserver.unsubscribe(this);
      _observedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    if (!mounted || !_isRouteVisible) return;
    setState(() {
      _isRouteVisible = false;
      _mapController = null;
    });
  }

  @override
  void didPopNext() {
    if (!mounted || _isRouteVisible) return;
    setState(() => _isRouteVisible = true);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _mapController = null;
    super.dispose();
  }

  Future<void> _reload({bool propagateError = false}) async {
    final version = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (await groupRole(widget.groupId) != 'ketua') {
        throw StateError('Akses ditolak');
      }
      final rows = await Supabase.instance.client
          .from('checkpoints')
          .select('id, nama_titik, tipe, urutan, latitude, longitude')
          .eq('touring_id', widget.touringId)
          .order('urutan', ascending: true);
      final key = rows
          .map(
            (point) =>
                '${point['id']}:${point['urutan']}:${point['latitude']}:${point['longitude']}',
          )
          .join('|');
      var route = _route;
      var usesRoads = _usesRoads;
      if (key != _routeKey) {
        final points = rows
            .map(
              (row) => LatLng(
                (row['latitude'] as num).toDouble(),
                (row['longitude'] as num).toDouble(),
              ),
            )
            .toList();
        debugPrint(
          '[RoutePlan][route] Sebelum panggil route_service: '
          'jumlah checkpoint=${points.length}',
        );
        final result = await _routeService.routeFor(points);
        debugPrint(
          '[RoutePlan][route] Setelah dapat hasil route_service: '
          'distance=${result.distanceMeters}, '
          'duration=${result.durationSeconds}, '
          'usesRoads=${result.usesRoads}',
        );
        route = result.coordinates;
        usesRoads = result.usesRoads;
        await _saveRouteSummary(result, propagateError: propagateError);
      }
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _checkpoints = rows;
        _route = route;
        _routeKey = key;
        _usesRoads = usesRoads;
        _loading = false;
      });
    } catch (error, stackTrace) {
      debugPrint('[RoutePlan][reload] ERROR: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted && version == _loadVersion) {
        setState(() {
          if (!propagateError) {
            _error = 'Gagal memuat checkpoint: $error';
          }
          _loading = false;
        });
      }
      if (propagateError) rethrow;
    }
  }

  Future<void> _saveRouteSummary(
    RouteResult result, {
    bool propagateError = false,
  }) async {
    final distance = result.distanceMeters;
    final duration = result.durationSeconds;
    if (distance == null ||
        !distance.isFinite ||
        distance < 0 ||
        duration == null ||
        duration < 0) {
      debugPrint(
        '[RoutePlan][summary] Simpan jarak/durasi dilewati: nilai tidak valid. '
        'distance=$distance, duration=$duration',
      );
      return;
    }

    debugPrint(
      '[RoutePlan][summary] Sebelum simpan jarak/durasi: '
      'touring_id=${widget.touringId}, '
      'distance=$distance, duration=$duration',
    );
    try {
      final updated = await Supabase.instance.client
          .from('tourings')
          .update({
            'total_jarak_meter': distance,
            'total_durasi_detik': duration,
          })
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .select('id')
          .timeout(const Duration(seconds: 10));
      if (updated.isEmpty) {
        throw StateError(
          'Tidak ada data touring yang diperbarui untuk ${widget.touringId}.',
        );
      }
      debugPrint(
        '[RoutePlan][summary] Setelah simpan jarak/durasi BERHASIL: '
        'response=$updated, distance=$distance, duration=$duration',
      );
    } catch (error, stackTrace) {
      debugPrint(
        '[RoutePlan][summary] Simpan jarak/durasi ERROR: '
        'touring_id=${widget.touringId}, error=$error',
      );
      debugPrintStack(stackTrace: stackTrace);
      if (propagateError) rethrow;
      // Saat initial load, ringkasan yang gagal tidak boleh menutup halaman.
    }
  }

  int get _nextOrder => _checkpoints.isEmpty
      ? 1
      : _checkpoints
                .map((point) => (point['urutan'] as num).toInt())
                .reduce((a, b) => a > b ? a : b) +
            1;

  Set<int> get _usedOrders =>
      _checkpoints.map((point) => (point['urutan'] as num).toInt()).toSet();

  Future<T?> _openWithoutActiveMap<T>(Widget page) async {
    try {
      await _mapController?.pauseMap();
    } catch (error) {
      debugPrint('RoutePlan: gagal menahan render peta: $error');
    }
    if (!mounted) return null;
    try {
      return await Navigator.of(context).push<T>(
        MaterialPageRoute<T>(fullscreenDialog: true, builder: (_) => page),
      );
    } finally {
      try {
        await _mapController?.resumeMap();
      } catch (error) {
        debugPrint('RoutePlan: gagal melanjutkan render peta: $error');
      }
    }
  }

  Future<void> _openCheckpointForm({
    LatLng? location,
    Map<String, dynamic>? checkpoint,
  }) async {
    if (_saving || _openingPage) return;
    _openingPage = true;
    try {
      final latitude =
          location?.latitude ?? (checkpoint?['latitude'] as num?)?.toDouble();
      final longitude =
          location?.longitude ?? (checkpoint?['longitude'] as num?)?.toDouble();
      if (latitude == null || longitude == null) {
        throw StateError('Koordinat checkpoint tidak tersedia.');
      }
      final saved = await _openWithoutActiveMap<bool>(
        AddCheckpointFormPage(
          touringId: widget.touringId,
          groupId: widget.groupId,
          latitude: latitude,
          longitude: longitude,
          initialOrder: checkpoint == null
              ? _nextOrder
              : (checkpoint['urutan'] as num).toInt(),
          usedOrders: _usedOrders,
          checkpoint: checkpoint,
          insertBeforeDestination:
              checkpoint == null &&
              _checkpoints.any((p) => p['tipe'] == 'tujuan'),
        ),
      );
      if (saved != true || !mounted) return;
      setState(() => _saving = true);
      debugPrint('[RoutePlan][checkpoint] Sebelum refresh tampilan peta');
      await _reload(propagateError: true);
      debugPrint('[RoutePlan][checkpoint] Refresh peta BERHASIL');
    } catch (error, stackTrace) {
      debugPrint('[RoutePlan][checkpoint] Gagal membuka/refresh form: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memperbarui checkpoint: $error')),
        );
      }
    } finally {
      _openingPage = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> checkpoint) async {
    if (_saving || _openingPage) return;
    _openingPage = true;
    try {
      final deleted = await _openWithoutActiveMap<bool>(
        DeleteCheckpointPage(
          touringId: widget.touringId,
          groupId: widget.groupId,
          checkpoint: checkpoint,
        ),
      );
      if (deleted != true || !mounted) return;
      setState(() => _saving = true);
      await _reload(propagateError: true);
    } catch (error, stackTrace) {
      debugPrint('[RoutePlan][checkpoint] Gagal menghapus/refresh: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menghapus checkpoint: $error')),
        );
      }
    } finally {
      _openingPage = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Susun Rute')),
    floatingActionButton: _loading || _error != null
        ? null
        : FloatingActionButton.extended(
            onPressed: _saving
                ? null
                : () => ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Ketuk lokasi di peta untuk menambah checkpoint.',
                      ),
                    ),
                  ),
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Tambah Titik'),
          ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!),
                TextButton(onPressed: _reload, child: const Text('Coba lagi')),
              ],
            ),
          )
        : Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('Ketuk lokasi di peta untuk menambah checkpoint.'),
              ),
              Expanded(
                flex: 3,
                child: _isRouteVisible
                    ? RouteMapView(
                        checkpoints: _checkpoints,
                        route: _route,
                        onMapClick: _handleMapTap,
                        onMapCreated: (controller) =>
                            _mapController = controller,
                      )
                    : const SizedBox.expand(),
              ),
              if (_checkpoints.length >= 2 && !_usesRoads)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Rute jalan tidak tersedia. Garis sementara menghubungkan checkpoint secara langsung.',
                  ),
                ),
              Expanded(
                flex: 2,
                child: _checkpoints.isEmpty
                    ? const Center(child: Text('Belum ada checkpoint.'))
                    : ListView.builder(
                        padding: const EdgeInsets.all(8),
                        itemCount: _checkpoints.length,
                        itemBuilder: (context, index) {
                          final point = _checkpoints[index];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: CircleAvatar(
                                child: Text('${point['urutan']}'),
                              ),
                              title: Text(
                                point['nama_titik']?.toString() ?? 'Checkpoint',
                              ),
                              subtitle: Text(point['tipe']?.toString() ?? ''),
                              trailing: Wrap(
                                children: [
                                  IconButton(
                                    tooltip: 'Edit',
                                    onPressed: _saving
                                        ? null
                                        : () => _openCheckpointForm(
                                            checkpoint: point,
                                          ),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  IconButton(
                                    tooltip: 'Hapus',
                                    onPressed: _saving
                                        ? null
                                        : () => _delete(point),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
  );
}
