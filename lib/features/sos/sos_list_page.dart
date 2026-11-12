import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/core/config/map_config.dart';
import 'package:liverride/features/touring/touring_common.dart';

class SosListPage extends StatefulWidget {
  const SosListPage({
    super.key,
    required this.touringId,
    required this.groupId,
  });

  final String touringId;
  final String groupId;

  @override
  State<SosListPage> createState() => _SosListPageState();
}

class _SosListPageState extends State<SosListPage> {
  List<Map<String, dynamic>> _requests = [];
  RealtimeChannel? _channel;
  bool _loading = true;
  bool _canManageSos = false;
  String? _error;
  final Set<String> _updating = {};

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final previousChannel = _channel;
    _channel = null;
    if (previousChannel != null) await _client.removeChannel(previousChannel);
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (!await _hasSosAccess()) {
        throw StateError('Tidak berhak menangani SOS');
      }
      await _client
          .from('tourings')
          .select('id')
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .single();
      if (!mounted) return;
      setState(() => _canManageSos = true);
      _subscribe();
      await _loadRequests();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _canManageSos = false;
        _error = 'Daftar SOS tidak dapat dibuka. Akses ini hanya untuk Ketua atau Leader touring.';
      });
    }
  }

  Future<bool> _hasSosAccess() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;
    if (await groupRole(widget.groupId) == 'ketua') return true;

    final leader = await _client
        .from('touring_participants')
        .select('id')
        .eq('touring_id', widget.touringId)
        .eq('user_id', userId)
        .eq('is_leader', true)
        .eq('status', 'confirmed')
        .maybeSingle();
    return leader != null;
  }

  void _subscribe() {
    _channel = _client
        .channel('sos_${widget.touringId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'sos_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'touring_id',
            value: widget.touringId,
          ),
          callback: (_) => unawaited(_loadRequests(showLoading: false)),
        )
        .subscribe();
  }

  Future<void> _loadRequests({bool showLoading = false}) async {
    if (showLoading && mounted) setState(() => _loading = true);
    try {
      final rows = await _client
          .from('sos_requests')
          .select(
            'id, touring_id, user_id, latitude, longitude, status, handled_by, resolved_at, created_at, profiles!sos_requests_user_id_fkey(nama, foto_profil_url)',
          )
          .eq('touring_id', widget.touringId)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _requests = List<Map<String, dynamic>>.from(rows);
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat SOS. Periksa koneksi internet lalu coba lagi.';
      });
    }
  }

  Future<void> _changeStatus(
    Map<String, dynamic> request,
    String expectedStatus,
    String nextStatus,
  ) async {
    final id = request['id'].toString();
    final userId = _client.auth.currentUser?.id;
    if (userId == null || _updating.contains(id)) return;
    setState(() => _updating.add(id));
    try {
      if (!await _hasSosAccess()) {
        throw StateError('Tidak berhak menangani SOS');
      }
      final values = <String, dynamic>{'status': nextStatus};
      if (nextStatus == 'in_progress') values['handled_by'] = userId;
      if (nextStatus == 'resolved') {
        values['resolved_at'] = DateTime.now().toUtc().toIso8601String();
      }
      final updated = await _client
          .from('sos_requests')
          .update(values)
          .eq('id', request['id'])
          .eq('touring_id', widget.touringId)
          .eq('status', expectedStatus)
          .select('id');
      if (updated.isEmpty) {
        await _loadRequests(showLoading: false);
        throw StateError('Status sudah berubah');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nextStatus == 'in_progress'
                  ? 'SOS sedang ditangani.'
                  : 'SOS telah diselesaikan.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Status SOS gagal diperbarui. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updating.remove(id));
    }
  }

  String _name(Map<String, dynamic> request) {
    final profile = request['profiles'];
    return profile is Map && profile['nama'] != null
        ? profile['nama'].toString()
        : 'Peserta';
  }

  String? _photoUrl(Map<String, dynamic> request) {
    final profile = request['profiles'];
    if (profile is Map) {
      final value = profile['foto_profil_url']?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  String _dateLabel(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '-';
    String two(int number) => number.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} '
        '${two(date.hour)}:${two(date.minute)}';
  }

  String _relativeTime(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '-';
    final difference = DateTime.now().difference(date);
    if (difference.isNegative || difference.inMinutes < 1) return 'Baru saja';
    if (difference.inMinutes < 60) return '${difference.inMinutes} menit lalu';
    if (difference.inHours < 24) return '${difference.inHours} jam lalu';
    if (difference.inDays < 7) return '${difference.inDays} hari lalu';
    return _dateLabel(value);
  }

  String _statusLabel(String status) => switch (status) {
    'open' => 'Open',
    'in_progress' => 'Ditangani',
    'resolved' => 'Selesai',
    _ => status,
  };

  Color _statusColor(String status) => switch (status) {
    'open' => Colors.red,
    'in_progress' => Colors.amber.shade700,
    'resolved' => Colors.green,
    _ => Colors.grey,
  };

  void _openMap(Map<String, dynamic> request) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => _SosMapPage(request: request)));
  }

  @override
  void dispose() {
    final channel = _channel;
    if (channel != null) unawaited(_client.removeChannel(channel));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pantau SOS')),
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
                  TextButton(
                    onPressed: _initialize,
                    child: const Text('Coba lagi'),
                  ),
                ],
              ),
            )
          : _requests.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.health_and_safety_outlined,
                      size: 72,
                      color: Theme.of(context).colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.45),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Belum ada permintaan darurat',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Semua peserta dalam kondisi aman.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _loadRequests(showLoading: false),
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _requests.length,
                itemBuilder: (context, index) {
                  final request = _requests[index];
                  final status = request['status']?.toString() ?? 'open';
                  final latitude = (request['latitude'] as num).toDouble();
                  final longitude = (request['longitude'] as num).toDouble();
                  final busy = _updating.contains(request['id'].toString());
                  return _SosRequestCard(
                    name: _name(request),
                    photoUrl: _photoUrl(request),
                    relativeTime: _relativeTime(request['created_at']),
                    status: status,
                    statusLabel: _statusLabel(status),
                    statusColor: _statusColor(status),
                    latitude: latitude,
                    longitude: longitude,
                    busy: busy,
                    canManage: _canManageSos,
                    onOpenMap: () => _openMap(request),
                    onAction: status == 'open'
                        ? () => _changeStatus(request, 'open', 'in_progress')
                        : () =>
                              _changeStatus(request, 'in_progress', 'resolved'),
                  );
                },
              ),
            ),
    );
  }
}

class _SosRequestCard extends StatelessWidget {
  const _SosRequestCard({
    required this.name,
    required this.photoUrl,
    required this.relativeTime,
    required this.status,
    required this.statusLabel,
    required this.statusColor,
    required this.latitude,
    required this.longitude,
    required this.busy,
    required this.canManage,
    required this.onOpenMap,
    required this.onAction,
  });

  final String name;
  final String? photoUrl;
  final String relativeTime;
  final String status;
  final String statusLabel;
  final Color statusColor;
  final double latitude;
  final double longitude;
  final bool busy;
  final bool canManage;
  final VoidCallback onOpenMap;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final initial = name.trim().isEmpty
        ? 'P'
        : name.trim().substring(0, 1).toUpperCase();
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 6, child: ColoredBox(color: statusColor)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: statusColor.withValues(alpha: 0.14),
                          foregroundColor: statusColor,
                          backgroundImage: photoUrl == null
                              ? null
                              : NetworkImage(photoUrl!),
                          child: photoUrl == null
                              ? Text(
                                  initial,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: statusColor,
                                    fontWeight: FontWeight.w700,
                                  ),
                                )
                              : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                relativeTime,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            statusLabel,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: statusColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: onOpenMap,
                          icon: const Icon(
                            Icons.location_on_outlined,
                            size: 18,
                          ),
                          label: const Text('Buka di Peta'),
                        ),
                      ],
                    ),
                    if (canManage && status != 'resolved') ...[
                      const Divider(height: 22),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.icon(
                          onPressed: busy ? null : onAction,
                          style: FilledButton.styleFrom(
                            backgroundColor: status == 'open'
                                ? const Color(0xFFF08C24)
                                : const Color(0xFF2E8B57),
                            foregroundColor: Colors.white,
                          ),
                          icon: busy
                              ? const SizedBox.square(
                                  dimension: 17,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  status == 'open'
                                      ? Icons.handyman_outlined
                                      : Icons.check_circle_outline,
                                  size: 19,
                                ),
                          label: Text(
                            busy
                                ? 'Memproses...'
                                : status == 'open'
                                ? 'Tangani'
                                : 'Selesai',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SosMapPage extends StatefulWidget {
  const _SosMapPage({required this.request});

  final Map<String, dynamic> request;

  @override
  State<_SosMapPage> createState() => _SosMapPageState();
}

class _SosMapPageState extends State<_SosMapPage> {
  Position? _ownPosition;
  bool _loadingOwnPosition = true;
  String? _locationMessage;

  double get _sosLatitude => (widget.request['latitude'] as num).toDouble();
  double get _sosLongitude => (widget.request['longitude'] as num).toDouble();

  String get _senderName {
    final profile = widget.request['profiles'];
    if (profile is Map) {
      final name = profile['nama']?.toString().trim();
      if (name != null && name.isNotEmpty) return name;
    }
    return 'Peserta';
  }

  String? get _distanceLabel {
    final ownPosition = _ownPosition;
    if (ownPosition == null) return null;
    final meters = Geolocator.distanceBetween(
      ownPosition.latitude,
      ownPosition.longitude,
      _sosLatitude,
      _sosLongitude,
    );
    return meters < 1000
        ? '${meters.round()} m'
        : '${(meters / 1000).toStringAsFixed(1)} km';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadOwnPosition());
  }

  Future<void> _loadOwnPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const _SosLocationException('GPS tidak aktif.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw const _SosLocationException('Izin lokasi tidak diberikan.');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      setState(() {
        _ownPosition = position;
        _loadingOwnPosition = false;
        _locationMessage = null;
      });
    } on _SosLocationException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingOwnPosition = false;
        _locationMessage = '${error.message} Lokasi Anda tidak tersedia.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingOwnPosition = false;
        _locationMessage =
            'Lokasi Anda tidak dapat diperoleh. Titik SOS tetap ditampilkan.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lokasi SOS')),
      body: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Icon(
                    _ownPosition == null
                        ? Icons.info_outline
                        : Icons.straighten,
                    color: _ownPosition == null
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _loadingOwnPosition
                          ? 'Mengambil posisi Anda...'
                          : _distanceLabel != null
                          ? 'Jarak ke $_senderName: $_distanceLabel'
                          : _locationMessage ?? 'Lokasi Anda tidak tersedia.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  if (_loadingOwnPosition)
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _SosLocationsMap(
              sosPosition: LatLng(_sosLatitude, _sosLongitude),
              senderName: _senderName,
              ownPosition: _ownPosition == null
                  ? null
                  : LatLng(_ownPosition!.latitude, _ownPosition!.longitude),
            ),
          ),
        ],
      ),
    );
  }
}

class _SosLocationException implements Exception {
  const _SosLocationException(this.message);

  final String message;
}

class _SosLocationsMap extends StatefulWidget {
  const _SosLocationsMap({
    required this.sosPosition,
    required this.senderName,
    required this.ownPosition,
  });

  final LatLng sosPosition;
  final String senderName;
  final LatLng? ownPosition;

  @override
  State<_SosLocationsMap> createState() => _SosLocationsMapState();
}

class _SosLocationsMapState extends State<_SosLocationsMap> {
  MapLibreMapController? _controller;
  bool _styleReady = false;
  int _drawVersion = 0;

  @override
  void didUpdateWidget(covariant _SosLocationsMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sosPosition != widget.sosPosition ||
        oldWidget.ownPosition != widget.ownPosition ||
        oldWidget.senderName != widget.senderName) {
      unawaited(_draw());
    }
  }

  Future<void> _draw() async {
    final controller = _controller;
    if (!_styleReady || controller == null) return;
    final version = ++_drawVersion;
    try {
      await controller.clearLines();
      await controller.clearCircles();
      await controller.clearSymbols();
      if (!mounted || version != _drawVersion) return;

      final ownPosition = widget.ownPosition;
      if (ownPosition != null) {
        await controller.addLine(
          LineOptions(
            geometry: [ownPosition, widget.sosPosition],
            lineColor: '#5C6BC0',
            lineWidth: 4,
            lineOpacity: 0.85,
          ),
        );
      }
      await _addMarker(
        controller,
        position: widget.sosPosition,
        color: '#D32F2F',
        label: widget.senderName,
      );
      if (ownPosition != null) {
        await _addMarker(
          controller,
          position: ownPosition,
          color: '#1976D2',
          label: 'Posisi Anda',
        );
      }
      if (!mounted || version != _drawVersion) return;
      await _fitCamera(controller);
    } catch (error) {
      debugPrint('Peta SOS gagal diperbarui: $error');
    }
  }

  Future<void> _addMarker(
    MapLibreMapController controller, {
    required LatLng position,
    required String color,
    required String label,
  }) async {
    await controller.addCircle(
      CircleOptions(
        geometry: position,
        circleColor: color,
        circleRadius: 11,
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 3,
      ),
    );
    await controller.addSymbol(
      SymbolOptions(
        geometry: position,
        textField: label,
        textSize: 13,
        textColor: color,
        textHaloColor: '#FFFFFF',
        textHaloWidth: 2,
        textOffset: const Offset(0, 2.1),
      ),
    );
  }

  Future<void> _fitCamera(MapLibreMapController controller) async {
    final ownPosition = widget.ownPosition;
    if (ownPosition == null) {
      await controller.animateCamera(
        CameraUpdate.newLatLngZoom(widget.sosPosition, 15),
      );
      return;
    }
    var minLatitude = ownPosition.latitude < widget.sosPosition.latitude
        ? ownPosition.latitude
        : widget.sosPosition.latitude;
    var maxLatitude = ownPosition.latitude > widget.sosPosition.latitude
        ? ownPosition.latitude
        : widget.sosPosition.latitude;
    var minLongitude = ownPosition.longitude < widget.sosPosition.longitude
        ? ownPosition.longitude
        : widget.sosPosition.longitude;
    var maxLongitude = ownPosition.longitude > widget.sosPosition.longitude
        ? ownPosition.longitude
        : widget.sosPosition.longitude;
    const minimumSpan = 0.001;
    if ((maxLatitude - minLatitude).abs() < minimumSpan) {
      final center = (maxLatitude + minLatitude) / 2;
      minLatitude = center - minimumSpan / 2;
      maxLatitude = center + minimumSpan / 2;
    }
    if ((maxLongitude - minLongitude).abs() < minimumSpan) {
      final center = (maxLongitude + minLongitude) / 2;
      minLongitude = center - minimumSpan / 2;
      maxLongitude = center + minimumSpan / 2;
    }
    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLatitude, minLongitude),
          northeast: LatLng(maxLatitude, maxLongitude),
        ),
        left: 56,
        top: 56,
        right: 56,
        bottom: 56,
      ),
    );
  }

  @override
  void dispose() {
    _drawVersion++;
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MapLibreMap(
    styleString: MapConfig.styleUrl,
    initialCameraPosition: CameraPosition(target: widget.sosPosition, zoom: 15),
    onMapCreated: (controller) => _controller = controller,
    onStyleLoadedCallback: () {
      _styleReady = true;
      unawaited(_draw());
    },
  );
}
