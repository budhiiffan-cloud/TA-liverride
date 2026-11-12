import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/core/navigation/navigation_observer.dart';
import 'package:liverride/features/ride_talk/ride_talk_page.dart';
import 'package:liverride/features/route_plan/route_map_view.dart';
import 'package:liverride/features/route_plan/route_service.dart';
import 'package:liverride/features/sos/sos_button_widget.dart';
import 'package:liverride/features/sos/sos_list_page.dart';
import 'package:liverride/features/touring/touring_common.dart';

import 'location_service.dart';
import 'position_state.dart';
import 'route_progress_matcher.dart';
import 'route_tracking_sessions.dart';
import '../route_plan/route_journey_presentation.dart';
import 'moving_geofence_monitor.dart';
import 'geofence_map_geometry.dart';
import '../chat/chat_page.dart';

class LiveTrackingMapPage extends StatefulWidget {
  const LiveTrackingMapPage({
    super.key,
    required this.touringId,
    required this.groupId,
    this.embedded = false,
    this.onTouringEnded,
  });
  final String touringId;
  final String groupId;
  final bool embedded;
  final Future<void> Function()? onTouringEnded;

  @override
  State<LiveTrackingMapPage> createState() => _LiveTrackingMapPageState();
}

class _LiveTrackingMapPageState extends State<LiveTrackingMapPage>
    with WidgetsBindingObserver, RouteAware {
  static final Map<String, MovingGeofenceMonitor> _geofenceSessions = {};
  final _locationService = LocationService();
  final _routeService = const RouteService();
  RealtimeChannel? _channel;
  RealtimeChannel? _profileChannel;
  RealtimeChannel? _sosChannel;
  Timer? _statusTimer;
  Timer? _geofenceTimer;
  MovingGeofenceMonitor? _geofenceMonitor;
  Map<String, double> _geofenceAlerts = {};
  bool _isTouringLeader = false;
  bool _geofenceLeaderFresh = false;
  Set<String> _geofenceUnavailable = {};
  String? _geofenceNotificationError;
  final _geofenceVersion = ValueNotifier<int>(0);
  List<Map<String, dynamic>> _checkpoints = [];
  List<LatLng> _route = [];
  RouteJourney? _routeJourney;
  LatLng? _lastFollowTarget;
  double? _lastFollowHeading;
  DateTime? _lastFollowTime;
  RouteProgressMatcher? _progressMatcher;
  Timer? _snapshotRetry;
  int _snapshotAttempt = 0;
  int _syncGeneration = 0;
  bool _snapshotLoading = false;
  String _connectionMessage = 'Menghubungkan posisi…';
  String _channelMessage = 'Realtime sedang menghubungkan';
  bool _sessionStopped = false;
  String _uploadMessage = 'GPS belum aktif';
  StreamSubscription<AuthState>? _authSubscription;
  Map<String, Map<String, dynamic>> _participants = {};
  Map<String, Map<String, dynamic>> _positions = {};
  List<Map<String, dynamic>> _markers = [];
  Map<String, dynamic> _touring = {};
  Map<String, dynamic>? _nextCheckpoint;
  MapLibreMapController? _mapController;
  LocationPositionUpdate? _lastOwnPosition;
  double? _distanceToNextCheckpoint;
  bool _isFollowMode = true;
  bool _loading = true;
  bool _sharing = false;
  bool _starting = false;
  bool _confirmedUser = false;
  bool _permissionDenied = false;
  bool _gpsDisabled = false;
  bool _canManageSos = false;
  int _openSosCount = 0;
  String? _openSosSenderName;
  int _sosLoadVersion = 0;
  String? _error;
  String? _locationMessage;
  PageRoute<dynamic>? _observedRoute;
  bool _isRouteVisible = true;
  final String? _sessionUserId = Supabase.instance.client.auth.currentUser?.id;

  void _stopSession() {
    _sessionStopped = true;
    _progressMatcher?.markUnavailable();
    _progressMatcher = null;
    _routeJourney = null;
    _syncGeneration++;
    _snapshotRetry?.cancel();
    _statusTimer?.cancel();
    _geofenceTimer?.cancel();
    unawaited(_locationService.stopTracking());
    for (final channel in [_channel, _profileChannel, _sosChannel]) {
      if (channel != null) {
        unawaited(Supabase.instance.client.removeChannel(channel));
      }
    }
    _channel = null;
    _profileChannel = null;
    _sosChannel = null;
    if (mounted) {
      setState(() {
        _sharing = false;
        _positions = {};
        _markers = [];
        _connectionMessage = 'Sesi tracking dihentikan';
      });
    }
  }

  Future<void> _refreshPositions() async {
    if (!mounted ||
        _sessionStopped ||
        _snapshotLoading ||
        Supabase.instance.client.auth.currentUser?.id != _sessionUserId) {
      return;
    }
    final version = _syncGeneration;
    _snapshotLoading = true;
    try {
      final rows = await Supabase.instance.client
          .from('live_positions')
          .select(
            'touring_id, user_id, latitude, longitude, heading, updated_at',
          )
          .eq('touring_id', widget.touringId)
          .timeout(const Duration(seconds: 10));
      if (!mounted || version != _syncGeneration) return;
      final positions = Map<String, Map<String, dynamic>>.from(_positions);
      PositionState.merge(positions, rows);
      setState(() {
        _positions = positions;
        _markers = _buildMarkers(positions, _participants);
        _connectionMessage = 'Posisi tersinkron';
      });
      _snapshotAttempt = 0;
      _snapshotRetry?.cancel();
      _evaluateGeofence();
    } catch (_) {
      if (!mounted || version != _syncGeneration) return;
      setState(
        () => _connectionMessage = 'Sinkronisasi gagal. Coba sinkronkan ulang.',
      );
      if (_snapshotAttempt < 3) {
        final seconds = 1 << _snapshotAttempt++;
        _snapshotRetry?.cancel();
        _snapshotRetry = Timer(
          Duration(seconds: seconds),
          () => unawaited(_refreshPositions()),
        );
      }
    } finally {
      if (version == _syncGeneration) _snapshotLoading = false;
    }
  }

  void _showRider(Map<String, dynamic> row) {
    final sample = PositionState.parse(row);
    final time =
        sample == null ||
            sample.recordedAt.isAfter(
              DateTime.now().toUtc().add(const Duration(seconds: 5)),
            )
        ? null
        : sample.recordedAt.toLocal();
    final label = time == null
        ? 'Waktu tidak tersedia/tidak valid'
        : time.toString();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(row['nama']?.toString() ?? 'Peserta'),
        content: Text(
          '${row['is_stale'] == true ? "Lokasi terakhir" : "Lokasi terbaru"}\nPembaruan GPS: $label',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      _,
    ) {
      if (Supabase.instance.client.auth.currentUser?.id != _sessionUserId) {
        RouteTrackingSessions.instance.retainUser(
          Supabase.instance.client.auth.currentUser?.id,
        );
        _stopSession();
      }
    });
    _load();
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
    setState(() {
      _isRouteVisible = true;
      _sharing = _locationService.isTracking;
    });
    if (_confirmedUser) unawaited(_startSharing());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_locationService.isTracking) _geofenceMonitor?.pause();
      _progressMatcher?.markUnavailable();
      _routeJourney = _progressMatcher?.journey;
      unawaited(_locationService.stopTracking());
      if (mounted) {
        setState(() {
          _sharing = false;
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_refreshPositions());
      if (_confirmedUser && !_sharing) unawaited(_startSharing());
    }
  }

  Future<void> _load() async {
    if (_sessionStopped) return;
    final version = _syncGeneration;
    _geofenceTimer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final role = await groupRole(widget.groupId);
      if (role == null) {
        throw StateError('Bukan anggota grup');
      }
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final touring = await client
          .from('tourings')
          .select(
            'status, titik_awal, titik_tujuan, total_jarak_meter, '
            'total_durasi_detik, started_at',
          )
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .single();
      if (touring['status'] != 'RUNNING') {
        RouteTrackingSessions.instance.endTouring(widget.touringId);
        throw StateError('Touring belum berlangsung atau sudah selesai');
      }
      final participantRows = await client
          .from('touring_participants')
          .select(
            'user_id, status, is_leader, is_sweeper, '
            'profiles!touring_participants_user_id_fkey(nama, foto_profil_url)',
          )
          .eq('touring_id', widget.touringId)
          .eq('status', 'confirmed');
      final participants = <String, Map<String, dynamic>>{};
      for (final row in participantRows) {
        participants[row['user_id'].toString()] = row;
      }
      final currentParticipant = participants[userId];
      final isTouringLeader = currentParticipant?['is_leader'] == true;
      final canManageSos =
          role == 'ketua' || currentParticipant?['is_leader'] == true;
      final checkpoints = await client
          .from('checkpoints')
          .select('id, nama_titik, tipe, urutan, latitude, longitude')
          .eq('touring_id', widget.touringId)
          .order('urutan', ascending: true);
      final progressRows = await client
          .from('checkpoint_progress')
          .select('checkpoint_id, status')
          .eq('user_id', userId)
          .eq('status', 'tiba');
      final reachedCheckpointIds = progressRows
          .map((row) => row['checkpoint_id'].toString())
          .toSet();
      Map<String, dynamic>? nextCheckpoint;
      for (final checkpoint in checkpoints) {
        if (!reachedCheckpointIds.contains(checkpoint['id'].toString())) {
          nextCheckpoint = Map<String, dynamic>.from(checkpoint);
          break;
        }
      }
      final route = await _routeService.routeFor(
        checkpoints
            .map(
              (row) => LatLng(
                (row['latitude'] as num).toDouble(),
                (row['longitude'] as num).toDouble(),
              ),
            )
            .toList(),
      );
      final positionRows = await client
          .from('live_positions')
          .select(
            'touring_id, user_id, latitude, longitude, heading, updated_at',
          )
          .eq('touring_id', widget.touringId);
      final positions = <String, Map<String, dynamic>>{};
      for (final row in positionRows) {
        positions[row['user_id'].toString()] = row;
      }
      if (!mounted || _sessionStopped || version != _syncGeneration) return;
      setState(() {
        _checkpoints = checkpoints;
        // Keep the complete ORS geometry immutable. Camera following and route
        // progress only read this list; neither may reorder or truncate it.
        _route = List<LatLng>.unmodifiable(route.coordinates);
        _progressMatcher = RouteTrackingSessions.instance.open(
          userId,
          widget.touringId,
          _route,
          startedAt: DateTime.tryParse(touring['started_at']?.toString() ?? ''),
        );
        _progressMatcher!.refreshAvailability();
        _routeJourney = _progressMatcher!.journey;
        _participants = participants;
        _positions = positions;
        _touring = touring;
        _nextCheckpoint = nextCheckpoint;
        _distanceToNextCheckpoint = null;
        _confirmedUser = participants.containsKey(userId);
        _isTouringLeader = isTouringLeader;
        _canManageSos = canManageSos;
        _markers = _buildMarkers(positions, participants);
        _loading = false;
      });
      _subscribe();
      _configureGeofence(userId);
      _subscribeProfiles();
      if (canManageSos) {
        _subscribeToSos();
        unawaited(_loadOpenSosCount());
      } else {
        await _removeSosChannel();
      }
      if (!mounted) return;
      _statusTimer?.cancel();
      _statusTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        unawaited(_checkStatus());
        if (mounted) {
          _refreshRouteAvailability();
          setState(() => _markers = _buildMarkers(_positions, _participants));
        }
      });
      if (_confirmedUser) unawaited(_startSharing());
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Gagal membuka live tracking. Periksa status touring dan koneksi Anda.';
          _loading = false;
        });
      }
    }
  }

  void _configureGeofence(String userId) {
    _geofenceTimer?.cancel();
    final leaders = _participants.entries
        .where((entry) => entry.value['is_leader'] == true)
        .map((entry) => entry.key)
        .toList();
    if (!_isTouringLeader || leaders.length != 1 || leaders.single != userId) {
      _geofenceMonitor = null;
      _geofenceAlerts = {};
      return;
    }
    final key = '$userId:${widget.touringId}';
    if (!_geofenceSessions.containsKey(key) && _geofenceSessions.length >= 64) {
      _geofenceSessions.remove(_geofenceSessions.keys.first);
    }
    _geofenceMonitor = _geofenceSessions.putIfAbsent(
      key,
      MovingGeofenceMonitor.new,
    );
    _geofenceTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _evaluateGeofence();
    });
  }

  Map<String, GeofencePosition> _geofencePositions() {
    final result = <String, GeofencePosition>{};
    for (final entry in _positions.entries) {
      final row = entry.value;
      final latitude = row['latitude'];
      final longitude = row['longitude'];
      final timestamp = DateTime.tryParse(row['updated_at']?.toString() ?? '');
      if (latitude is num && longitude is num && timestamp != null) {
        result[entry.key] = GeofencePosition(
          latitude.toDouble(),
          longitude.toDouble(),
          timestamp.toUtc(),
        );
      }
    }
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final own = _lastOwnPosition;
    if (userId != null && own != null && own.recordedAt != null) {
      result[userId] = GeofencePosition(
        own.latitude,
        own.longitude,
        own.recordedAt!,
      );
    }
    return result;
  }

  void _evaluateGeofence() {
    final monitor = _geofenceMonitor;
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        monitor == null ||
        userId == null ||
        !_locationService.isTracking ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    final now = DateTime.now().toUtc();
    final positions = _geofencePositions();
    final events = monitor.evaluate(
      now: now,
      leaderId: userId,
      participantIds: _participants.keys.toSet(),
      positions: positions,
    );
    setState(() {
      _geofenceAlerts = monitor.activeAlerts;
      _geofenceLeaderFresh = positions[userId]?.isFresh(now) ?? false;
      _geofenceUnavailable = _participants.keys
          .where((id) => !(positions[id]?.isFresh(now) ?? false))
          .toSet();
    });
    _geofenceVersion.value++;
    for (final event in events) {
      unawaited(_notifyGeofence(event, userId));
    }
  }

  String _riderName(String userId) {
    final profile = _participants[userId]?['profiles'];
    final name = profile is Map ? profile['nama']?.toString().trim() : null;
    return name == null || name.isEmpty ? 'Peserta' : name;
  }

  Future<void> _notifyGeofence(GeofenceEvent event, String leaderId) async {
    final name = _riderName(event.userId);
    final message = event.outside
        ? '$name berada di luar batas rombongan '
              '(${event.distanceMeters.round()} m dari Leader) selama minimal 30 detik.'
        : '$name sudah kembali mendekat ke rombongan '
              '(${event.distanceMeters.round()} m dari Leader).';
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
    try {
      // Gunakan tipe status touring yang sudah digunakan aplikasi/skema.
      await Supabase.instance.client
          .from('notifications')
          .insert({
            'user_id': leaderId,
            'tipe': 'status_touring',
            'judul': event.outside
                ? 'Geofencing: Rider di Luar Batas'
                : 'Geofencing: Rider Kembali Mendekat',
            'isi': message,
            'related_id': widget.touringId,
          })
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      if (mounted) {
        setState(() {
          _geofenceNotificationError =
              'Peringatan tampil di peta, tetapi gagal disimpan ke Notifikasi. '
              'Periksa koneksi dan izin data.';
        });
        _geofenceVersion.value++;
      }
    }
  }

  Future<void> _showGeofenceDetails() async {
    await showDialog<void>(
      context: context,
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _geofenceVersion,
        builder: (context, _, _) => AlertDialog(
          title: const Text('Geofencing Rombongan'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pusat: posisi Leader. Peringatan muncul jika jarak '
                  'langsung lebih dari 1000 m selama 30 detik. '
                  'Rider dianggap kembali mendekat pada jarak 950 m atau kurang.',
                ),
                const SizedBox(height: 12),
                if (_geofenceMonitor == null)
                  const Text(
                    'Touring harus memiliki tepat satu Leader untuk mengaktifkan geofencing.',
                  ),
                if (!_geofenceLeaderFresh)
                  const Text('Menunggu lokasi GPS terbaru dari Leader.'),
                if (_geofenceAlerts.isEmpty && _geofenceLeaderFresh)
                  const Text(
                    'Belum ada rider yang terdeteksi di luar batas selama 30 detik.',
                  ),
                for (final entry in _geofenceAlerts.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.orange,
                    ),
                    title: Text(_riderName(entry.key)),
                    subtitle: Text(
                      (!_geofenceLeaderFresh ||
                              _geofenceUnavailable.contains(entry.key))
                          ? 'Lokasi terbaru belum tersedia; menunggu konfirmasi kembali.'
                          : '${entry.value.round()} m dari Leader',
                    ),
                  ),
                if (_geofenceUnavailable.isNotEmpty)
                  Text(
                    'Lokasi belum tersedia/kedaluwarsa: '
                    '${_geofenceUnavailable.map(_riderName).join(', ')}. '
                    'Data ini tidak digunakan untuk memicu peringatan baru.',
                  ),
                if (_geofenceNotificationError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _geofenceNotificationError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup'),
            ),
          ],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _buildMarkers(
    Map<String, Map<String, dynamic>> positions,
    Map<String, Map<String, dynamic>> participants,
  ) {
    final result = <Map<String, dynamic>>[];
    for (final entry in positions.entries) {
      final participant = participants[entry.key];
      if (participant == null) continue;
      if (PositionState.parse(entry.value) == null) continue;
      final stale = !PositionState.fresh(entry.value, DateTime.now().toUtc());
      final profile = participant['profiles'];
      final name = profile is Map<String, dynamic>
          ? profile['nama']?.toString()
          : null;
      result.add({
        ...entry.value,
        'is_stale': stale,
        'user_id': entry.key,
        'latitude': entry.value['latitude'],
        'longitude': entry.value['longitude'],
        'heading': (entry.value['heading'] as num?)?.toDouble() ?? 0,
        'nama': name == null || name.isEmpty ? 'Peserta' : name,
        'foto_profil_url': profile is Map<String, dynamic>
            ? profile['foto_profil_url']?.toString()
            : null,
        'is_leader': participant['is_leader'] == true,
        'is_sweeper': participant['is_sweeper'] == true,
      });
    }
    return result;
  }

  void _subscribe() {
    if (_channel != null) return;
    final version = _syncGeneration;
    final client = Supabase.instance.client;
    _channel = client
        .channel('live_positions_${widget.touringId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'live_positions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'touring_id',
            value: widget.touringId,
          ),
          callback: (payload) {
            if (!mounted || version != _syncGeneration) return;
            final row = payload.eventType == PostgresChangeEvent.delete
                ? payload.oldRecord
                : payload.newRecord;
            final userId = row['user_id']?.toString();
            if (userId == null) return;
            final positions = Map<String, Map<String, dynamic>>.from(
              _positions,
            );
            if (payload.eventType == PostgresChangeEvent.delete) {
              positions.remove(userId);
            } else {
              PositionState.merge(positions, [Map<String, dynamic>.from(row)]);
            }
            setState(() {
              _positions = positions;
              _markers = _buildMarkers(positions, _participants);
            });
            _evaluateGeofence();
          },
        )
        .subscribe((status, error) {
          if (!mounted || version != _syncGeneration) return;
          if (status == RealtimeSubscribeStatus.subscribed) {
            setState(() => _channelMessage = 'Realtime terhubung');
            _snapshotAttempt = 0;
            unawaited(_refreshPositions());
          } else {
            setState(
              () => _channelMessage =
                  'Koneksi posisi terputus; menghubungkan kembali…',
            );
          }
        });
  }

  void _subscribeProfiles() {
    if (_profileChannel != null) return;
    _profileChannel = Supabase.instance.client
        .channel('live_profiles_${widget.touringId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            if (!mounted) return;
            final userId = payload.newRecord['id']?.toString();
            if (userId == null || !_participants.containsKey(userId)) return;
            final participants = Map<String, Map<String, dynamic>>.from(
              _participants,
            );
            final participant = Map<String, dynamic>.from(
              participants[userId]!,
            );
            final oldProfile = participant['profiles'];
            final profile = oldProfile is Map
                ? Map<String, dynamic>.from(oldProfile)
                : <String, dynamic>{};
            profile['nama'] = payload.newRecord['nama'];
            profile['foto_profil_url'] = payload.newRecord['foto_profil_url'];
            participant['profiles'] = profile;
            participants[userId] = participant;
            setState(() {
              _participants = participants;
              _markers = _buildMarkers(_positions, participants);
            });
          },
        )
        .subscribe();
  }

  void _subscribeToSos() {
    if (_sosChannel != null) return;
    _sosChannel = Supabase.instance.client
        .channel('sos_badge_live_${widget.touringId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'sos_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'touring_id',
            value: widget.touringId,
          ),
          callback: (_) => unawaited(_loadOpenSosCount()),
        )
        .subscribe();
  }

  Future<void> _loadOpenSosCount() async {
    final version = ++_sosLoadVersion;
    try {
      final rows = await Supabase.instance.client
          .from('sos_requests')
          .select('id, created_at, profiles!sos_requests_user_id_fkey(nama)')
          .eq('touring_id', widget.touringId)
          .eq('status', 'open')
          .order('created_at', ascending: false);
      if (!mounted || version != _sosLoadVersion) return;
      String? senderName;
      if (rows.length == 1) {
        final profile = rows.first['profiles'];
        if (profile is Map) senderName = profile['nama']?.toString().trim();
      }
      setState(() {
        _openSosCount = rows.length;
        _openSosSenderName = senderName == null || senderName.isEmpty
            ? null
            : senderName;
      });
    } catch (_) {
      // Badge akan dicoba lagi saat ada event Realtime berikutnya.
    }
  }

  Future<void> _removeSosChannel() async {
    _sosLoadVersion++;
    final channel = _sosChannel;
    _sosChannel = null;
    if (channel != null) {
      await Supabase.instance.client.removeChannel(channel);
    }
    if (mounted) {
      setState(() {
        _openSosCount = 0;
        _openSosSenderName = null;
      });
    }
  }

  String get _sosBannerText {
    if (_openSosCount > 1) return '$_openSosCount Permintaan SOS!';
    return 'SOS dari ${_openSosSenderName ?? 'Peserta'}!';
  }

  Future<void> _checkStatus() async {
    try {
      final row = await Supabase.instance.client
          .from('tourings')
          .select('status')
          .eq('id', widget.touringId)
          .single();
      if (!mounted || row['status'] == 'RUNNING') return;
      RouteTrackingSessions.instance.endTouring(widget.touringId);
      _stopSession();
      final userId = Supabase.instance.client.auth.currentUser?.id;
      _geofenceSessions.remove('$userId:${widget.touringId}');
      await _locationService.stopTracking();
      _statusTimer?.cancel();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Touring tidak berlangsung lagi. Tracking dihentikan.',
            ),
          ),
        );
        if (widget.embedded) {
          await widget.onTouringEnded?.call();
        } else if (mounted) {
          Navigator.of(context).pop();
        }
      }
    } catch (_) {
      // Kegagalan sementara akan diperiksa ulang pada interval berikutnya.
    }
  }

  Future<void> _startSharing() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (_starting ||
        _sessionStopped ||
        _sharing ||
        !_confirmedUser ||
        !mounted ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    setState(() {
      _starting = true;
      _locationMessage = null;
      _permissionDenied = false;
      _gpsDisabled = false;
    });
    try {
      await _locationService.startTracking(
        widget.touringId,
        onPositionUpdate: _handleOwnPositionUpdate,
        onUploadState: (message) {
          if (mounted) setState(() => _uploadMessage = message);
        },
        onError: (message) {
          if (mounted) {
            setState(() {
              _locationMessage = message;
              _sharing = false;
              _progressMatcher?.markUnavailable();
              _routeJourney = _progressMatcher?.journey;
            });
          }
        },
        onStopped: () {
          RouteTrackingSessions.instance.endTouring(widget.touringId);
          if (mounted) {
            setState(() {
              _sharing = false;
              _locationMessage =
                  'Touring tidak berlangsung lagi. Tracking dihentikan.';
            });
          }
        },
      );
      if (!mounted) {
        await _locationService.stopTracking();
        return;
      }
      if (mounted) {
        setState(() {
          _sharing = _locationService.isTracking;
          _uploadMessage = 'Menunggu sampel GPS untuk dikirim';
          _locationMessage = null;
        });
      }
    } on LocationServiceException catch (error) {
      if (mounted) {
        setState(() {
          _locationMessage = error.message;
          _permissionDenied = error.message.startsWith('Izin lokasi');
          _gpsDisabled = error.message.startsWith('GPS');
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _locationMessage = 'Tidak dapat memulai tracking. Silakan coba lagi.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _starting = false;
        });
      }
    }
  }

  int get _activeMemberCount => _positions.entries
      .where(
        (entry) =>
            _participants.containsKey(entry.key) &&
            PositionState.fresh(entry.value, DateTime.now().toUtc()),
      )
      .length;

  void _handleOwnPositionUpdate(LocationPositionUpdate update) {
    if (!mounted) return;
    final checkpoint = _nextCheckpoint;
    double? distance;
    if (checkpoint != null) {
      distance = Geolocator.distanceBetween(
        update.latitude,
        update.longitude,
        (checkpoint['latitude'] as num).toDouble(),
        (checkpoint['longitude'] as num).toDouble(),
      );
    }
    final previousStatus = _progressMatcher?.status;
    _progressMatcher?.update(
      LatLng(update.latitude, update.longitude),
      update.recordedAt,
      accuracy: update.accuracy,
    );
    setState(() {
      _lastOwnPosition = update;
      _distanceToNextCheckpoint = distance;
      _routeJourney = _progressMatcher?.journey;
    });
    _announceRouteStatus(previousStatus);
    _evaluateGeofence();
    if (_isFollowMode) unawaited(_followPosition(update));
  }

  void _announceRouteStatus(RouteTravelStatus? previous) {
    final current = _progressMatcher?.status;
    if (!mounted ||
        current == null ||
        current == previous ||
        previous == null) {
      return;
    }
    // Only transitions generate a message. Samples never repeatedly alert.
    if (current == RouteTravelStatus.offRoute ||
        previous == RouteTravelStatus.offRoute) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(current.label)));
    }
  }

  void _refreshRouteAvailability() {
    final previous = _progressMatcher?.status;
    _progressMatcher?.refreshAvailability();
    final journey = _progressMatcher?.journey;
    if (mounted && journey != _routeJourney) {
      setState(() => _routeJourney = journey);
    }
    _announceRouteStatus(previous);
  }

  Future<void> _followPosition(LocationPositionUpdate update) async {
    final controller = _mapController;
    if (!mounted || !_isFollowMode || controller == null) return;
    final target = LatLng(update.latitude, update.longitude);
    final now = DateTime.now();
    final headingDelta = _lastFollowHeading == null
        ? 360.0
        : ((update.heading - _lastFollowHeading! + 540) % 360 - 180).abs();
    if (_lastFollowTime != null &&
        (now.difference(_lastFollowTime!) < const Duration(milliseconds: 700) ||
            (_lastFollowTarget != null &&
                RouteProgressMatcher.distance(_lastFollowTarget!, target) < 3 &&
                headingDelta < 10))) {
      return;
    }
    _lastFollowTime = now;
    try {
      await controller.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: LatLng(update.latitude, update.longitude),
            zoom: 16,
            bearing: update.heading,
            tilt: 45,
          ),
        ),
        duration: const Duration(milliseconds: 650),
      );
      _lastFollowTarget = target;
      _lastFollowHeading = update.heading;
      _lastFollowTime = now;
    } catch (_) {
      // Update berikutnya akan mencoba mengikuti posisi lagi.
    }
  }

  void _disableFollowMode() {
    if (!_isFollowMode || !mounted) return;
    _lastFollowTime = null;
    _lastFollowTarget = null;
    _lastFollowHeading = null;
    setState(() => _isFollowMode = false);
  }

  String get _nextCheckpointLabel {
    final checkpoint = _nextCheckpoint;
    if (checkpoint == null) return 'Semua checkpoint tercapai';
    final name =
        checkpoint['nama_titik']?.toString() ?? 'checkpoint berikutnya';
    final distance = _distanceToNextCheckpoint;
    if (distance == null) return 'Menuju $name: menghitung jarak...';
    final distanceLabel = distance < 1000
        ? '${distance.round()} m'
        : '${(distance / 1000).toStringAsFixed(1)} km';
    return 'Menuju $name: $distanceLabel';
  }

  String get _distanceLabel {
    final meters = (_touring['total_jarak_meter'] as num?)?.toDouble();
    if (meters == null) return '-';
    return '${(meters / 1000).toStringAsFixed(meters >= 10000 ? 0 : 1)} km';
  }

  String get _durationLabel {
    final seconds = (_touring['total_durasi_detik'] as num?)?.toInt();
    if (seconds == null) return '-';
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    return hours > 0 ? '${hours}j ${minutes}m' : '${minutes}m';
  }

  String get _arrivalLabel {
    final startedAt = DateTime.tryParse(
      _touring['started_at']?.toString() ?? '',
    );
    final seconds = (_touring['total_durasi_detik'] as num?)?.toInt();
    if (startedAt == null || seconds == null) return '-';
    final arrival = startedAt.add(Duration(seconds: seconds)).toLocal();
    return '${arrival.hour.toString().padLeft(2, '0')}:'
        '${arrival.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _recenterOnUser() async {
    if (mounted) setState(() => _isFollowMode = true);
    final latestPosition = _lastOwnPosition;
    if (latestPosition != null) {
      await _followPosition(latestPosition);
      return;
    }
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final position = userId == null ? null : _positions[userId];
    final controller = _mapController;
    if (position == null || controller == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Posisi Anda belum tersedia.')),
        );
      }
      return;
    }
    final update = LocationPositionUpdate(
      latitude: (position['latitude'] as num).toDouble(),
      longitude: (position['longitude'] as num).toDouble(),
      heading: 0,
      accuracy: 0,
    );
    _lastOwnPosition = update;
    await _followPosition(update);
  }

  Future<void> _openRideTalk() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RideTalkPage(touringId: widget.touringId),
      ),
    );
  }

  Future<void> _showTravelMembers() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Anggota perjalanan')),
            for (final entry in _participants.entries)
              ListTile(
                leading: Icon(
                  entry.value['is_leader'] == true
                      ? Icons.flag_outlined
                      : Icons.person_outline,
                ),
                title: Text(
                  entry.value['profiles'] is Map
                      ? (entry.value['profiles'] as Map)['nama']?.toString() ??
                            'Peserta'
                      : 'Peserta',
                ),
                subtitle: Text(
                  entry.value['is_leader'] == true
                      ? 'Leader'
                      : entry.value['is_sweeper'] == true
                      ? 'Sweeper'
                      : 'Anggota',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showTravelCheckpoints() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Checkpoint perjalanan')),
            for (var i = 0; i < _checkpoints.length; i++)
              ListTile(
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text(
                  _checkpoints[i]['nama_titik']?.toString() ?? 'Checkpoint',
                ),
                subtitle: Text(_checkpoints[i]['tipe']?.toString() ?? ''),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSosList() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SosListPage(touringId: widget.touringId, groupId: widget.groupId),
      ),
    );
    if (mounted) unawaited(_loadOpenSosCount());
  }

  @override
  void dispose() {
    if (_locationService.isTracking) _geofenceMonitor?.pause();
    // The next page may reuse observations, but cannot connect across closure.
    _progressMatcher?.markUnavailable();
    _syncGeneration++;
    _snapshotRetry?.cancel();
    unawaited(_authSubscription?.cancel());
    appRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _statusTimer?.cancel();
    _geofenceTimer?.cancel();
    _geofenceVersion.dispose();
    final channel = _channel;
    if (channel != null) {
      unawaited(Supabase.instance.client.removeChannel(channel));
    }
    final profileChannel = _profileChannel;
    if (profileChannel != null) {
      unawaited(Supabase.instance.client.removeChannel(profileChannel));
    }
    final sosChannel = _sosChannel;
    if (sosChannel != null) {
      unawaited(Supabase.instance.client.removeChannel(sosChannel));
    }
    unawaited(_locationService.stopTracking());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      centerTitle: true,
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      title: const Text('Live Tracking', style: TextStyle(color: Colors.white)),
      actions: [
        if (_isTouringLeader)
          IconButton(
            tooltip: 'Geofencing rombongan',
            onPressed: _showGeofenceDetails,
            icon: Badge.count(
              count: _geofenceAlerts.length,
              isLabelVisible: _geofenceAlerts.isNotEmpty,
              child: const Icon(Icons.radar),
            ),
          ),
        if (_canManageSos)
          IconButton(
            tooltip: 'Pantau SOS',
            onPressed: _openSosList,
            icon: Badge.count(
              count: _openSosCount,
              isLabelVisible: _openSosCount > 0,
              backgroundColor: Colors.red,
              child: const Icon(Icons.notifications_active_outlined),
            ),
          ),
        PopupMenuButton<String>(
          tooltip: 'Menu live tracking',
          icon: const Icon(Icons.more_vert),
          onSelected: (value) {
            if (value == 'members') unawaited(_showTravelMembers());
            if (value == 'checkpoints') unawaited(_showTravelCheckpoints());
            if (value == 'chat') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ChatPage(
                    touringId: widget.touringId,
                    groupId: widget.groupId,
                  ),
                ),
              );
            }
            if (value == 'status') {
              showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Status Live Tracking'),
                  content: Text(
                    '${_sharing ? "GPS aktif" : "GPS tidak aktif"}\n$_uploadMessage\n$_channelMessage\n$_connectionMessage',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Tutup'),
                    ),
                  ],
                ),
              );
            }
            if (value == 'location') _recenterOnUser();
            if (value == 'retry') _startSharing();
            if (value == 'sync') {
              _snapshotAttempt = 0;
              unawaited(_refreshPositions());
            }
            if (value == 'route') {
              _progressMatcher?.reset(clearObservations: false);
              final latest = _lastOwnPosition;
              if (latest != null) _handleOwnPositionUpdate(latest);
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 'members',
              child: Text('Anggota perjalanan'),
            ),
            const PopupMenuItem(
              value: 'checkpoints',
              child: Text('Checkpoint perjalanan'),
            ),
            const PopupMenuItem(value: 'chat', child: Text('Chat touring')),
            const PopupMenuItem(
              value: 'status',
              child: Text('Status GPS dan koneksi'),
            ),
            const PopupMenuItem(
              value: 'sync',
              child: Text('Sinkronkan ulang posisi'),
            ),
            const PopupMenuItem(
              value: 'route',
              child: Text('Cocokkan ulang progres rute'),
            ),
            const PopupMenuItem(
              value: 'location',
              child: Text('Pusatkan lokasi saya'),
            ),
            if (_confirmedUser && !_sharing && !_starting)
              const PopupMenuItem(
                value: 'retry',
                child: Text('Coba bagikan lokasi'),
              ),
          ],
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!),
                TextButton(onPressed: _load, child: const Text('Coba lagi')),
              ],
            ),
          )
        : Stack(
            children: [
              Positioned.fill(
                child: _isRouteVisible
                    ? Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) => _disableFollowMode(),
                        child: RouteMapView(
                          checkpoints: _checkpoints,
                          route: _route,
                          journey: _routeJourney,
                          livePositions: _markers,
                          geofenceCenter: geofenceLeaderCenter(
                            _participants,
                            _geofencePositions(),
                            DateTime.now().toUtc(),
                          ),
                          onRiderTap: _showRider,
                          onMapCreated: (controller) {
                            _mapController = controller;
                            _lastFollowTarget = null;
                            _lastFollowHeading = null;
                            _lastFollowTime = null;
                            final latestPosition = _lastOwnPosition;
                            if (_isFollowMode && latestPosition != null) {
                              unawaited(_followPosition(latestPosition));
                            }
                          },
                        ),
                      )
                    : const SizedBox.expand(),
              ),
              Positioned(
                left: 12,
                right: 12,
                top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
                child: IgnorePointer(
                  ignoring: !_canManageSos || _openSosCount == 0,
                  child: AnimatedSlide(
                    offset: _canManageSos && _openSosCount > 0
                        ? Offset.zero
                        : const Offset(0, -0.45),
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: _canManageSos && _openSosCount > 0 ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: _SosWarningBanner(
                        text: _sosBannerText,
                        onTap: _openSosList,
                      ),
                    ),
                  ),
                ),
              ),
              if (_isTouringLeader &&
                  (_geofenceAlerts.isNotEmpty ||
                      _geofenceNotificationError != null))
                Positioned(
                  left: 12,
                  right: 12,
                  top:
                      MediaQuery.paddingOf(context).top +
                      kToolbarHeight +
                      (_canManageSos && _openSosCount > 0 ? 78 : 8),
                  child: Material(
                    color: Colors.orange.shade100,
                    borderRadius: BorderRadius.circular(14),
                    child: ListTile(
                      leading: const Icon(
                        Icons.radar,
                        color: Color(0xFF663C00),
                      ),
                      title: Text(
                        _geofenceAlerts.isEmpty
                            ? 'Notifikasi geofencing gagal disimpan'
                            : '${_geofenceAlerts.length} rider di luar batas rombongan',
                        style: const TextStyle(color: Color(0xFF663C00)),
                      ),
                      subtitle: const Text(
                        'Ketuk untuk melihat detail',
                        style: TextStyle(color: Color(0xFF663C00)),
                      ),
                      onTap: _showGeofenceDetails,
                    ),
                  ),
                ),
              if (_routeJourney != null)
                Positioned(
                  left: 12,
                  right: 12,
                  top:
                      MediaQuery.paddingOf(context).top +
                      kToolbarHeight +
                      (_canManageSos && _openSosCount > 0 ? 78 : 8) +
                      (_isTouringLeader &&
                              (_geofenceAlerts.isNotEmpty ||
                                  _geofenceNotificationError != null)
                          ? 96
                          : 0),
                  child: RouteJourneyPanel(journey: _routeJourney!),
                ),
              Positioned(
                right: 16,
                bottom: 324,
                child: FloatingActionButton.small(
                  heroTag: 'recenter-live-tracking',
                  tooltip: 'Lokasi saya',
                  onPressed: _recenterOnUser,
                  backgroundColor: Theme.of(context).colorScheme.surface,
                  foregroundColor: _isFollowMode
                      ? Colors.cyan.shade600
                      : Colors.grey.shade600,
                  child: Icon(
                    _isFollowMode
                        ? Icons.my_location
                        : Icons.my_location_outlined,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: _TrackingInfoCard(
                  start: _touring['titik_awal']?.toString() ?? 'Titik awal',
                  destination: _touring['titik_tujuan']?.toString() ?? 'Tujuan',
                  activeMembers: _activeMemberCount,
                  distance: _distanceLabel,
                  duration: _durationLabel,
                  arrival: _arrivalLabel,
                  nextCheckpoint: _nextCheckpointLabel,
                  locationMessage: _locationMessage,
                  permissionDenied: _permissionDenied,
                  gpsDisabled: _gpsDisabled,
                  onOpenRideTalk: _openRideTalk,
                  onOpenAppSettings: openAppSettings,
                  onOpenLocationSettings: Geolocator.openLocationSettings,
                  touringId: widget.touringId,
                ),
              ),
            ],
          ),
  );
}

class _SosWarningBanner extends StatelessWidget {
  const _SosWarningBanner({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.amber,
    elevation: 8,
    shadowColor: Colors.black38,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Color(0xFF3D2E00),
                size: 27,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: const Color(0xFF3D2E00),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF3D2E00)),
            ],
          ),
        ),
      ),
    ),
  );
}

class _TrackingInfoCard extends StatelessWidget {
  const _TrackingInfoCard({
    required this.start,
    required this.destination,
    required this.activeMembers,
    required this.distance,
    required this.duration,
    required this.arrival,
    required this.nextCheckpoint,
    required this.locationMessage,
    required this.permissionDenied,
    required this.gpsDisabled,
    required this.onOpenRideTalk,
    required this.onOpenAppSettings,
    required this.onOpenLocationSettings,
    required this.touringId,
  });

  final String start;
  final String destination;
  final int activeMembers;
  final String distance;
  final String duration;
  final String arrival;
  final String nextCheckpoint;
  final String? locationMessage;
  final bool permissionDenied;
  final bool gpsDisabled;
  final VoidCallback onOpenRideTalk;
  final VoidCallback onOpenAppSettings;
  final VoidCallback onOpenLocationSettings;
  final String touringId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      elevation: 16,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$start → $destination',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  const Icon(Icons.circle, color: Color(0xFF2EAD68), size: 9),
                  const SizedBox(width: 7),
                  Text(
                    '$activeMembers anggota aktif',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _Metric(
                      icon: Icons.route_outlined,
                      value: distance,
                      label: 'Jarak',
                    ),
                  ),
                  Expanded(
                    child: _Metric(
                      icon: Icons.schedule_outlined,
                      value: duration,
                      label: 'Estimasi',
                    ),
                  ),
                  Expanded(
                    child: _Metric(
                      icon: Icons.flag_outlined,
                      value: arrival,
                      label: 'Tiba',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.navigation_outlined,
                    size: 19,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      nextCheckpoint,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (locationMessage != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        locationMessage!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ),
                    if (permissionDenied)
                      TextButton(
                        onPressed: onOpenAppSettings,
                        child: const Text('Pengaturan'),
                      ),
                    if (gpsDisabled)
                      TextButton(
                        onPressed: onOpenLocationSettings,
                        child: const Text('Aktifkan GPS'),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onOpenRideTalk,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.cyan.shade700,
                        side: BorderSide(color: Colors.cyan.shade700),
                      ),
                      icon: const Icon(Icons.mic_none_outlined, size: 19),
                      label: const Text('Ride Talk'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SosButtonWidget(touringId: touringId, compact: true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      children: [
        Icon(icon, color: colors.primary, size: 21),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
