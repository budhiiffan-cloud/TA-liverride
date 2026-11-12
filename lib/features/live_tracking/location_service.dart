import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'latest_sample_sender.dart';

class LocationServiceException implements Exception {
  const LocationServiceException(this.message, {this.openSettings = false});
  final String message;
  final bool openSettings;
}

class LocationPositionUpdate {
  const LocationPositionUpdate({
    required this.latitude,
    required this.longitude,
    required this.heading,
    required this.accuracy,
    this.recordedAt,
  });

  final double latitude;
  final double longitude;
  final double heading;
  final double accuracy;
  final DateTime? recordedAt;
}

class LocationService {
  static final Map<String, LocationService> _trackingOwners = {};
  String? _trackingKey;
  StreamSubscription<Position>? _subscription;
  Timer? _heartbeatTimer;
  LatestSampleSender<({Position position, double heading})>? _sender;
  int _generation = 0;
  Position? _previousPosition;
  Position? _headingAnchor;
  double _lastHeading = 0;

  bool get isTracking =>
      _subscription != null &&
      _trackingKey != null &&
      identical(_trackingOwners[_trackingKey], this);

  static const double _minimumHeadingDistanceMeters = 5;
  static const double _maximumAcceptedAccuracyMeters = 25;

  void _ensureActive(int generation) {
    if (generation != _generation) {
      throw const LocationServiceException('Tracking dibatalkan.');
    }
  }

  Future<void> requestLocationPermission() async {
    var permission = await Permission.locationWhenInUse.status;
    if (!permission.isGranted) {
      permission = await Permission.locationWhenInUse.request();
    }
    if (!permission.isGranted) {
      throw LocationServiceException(
        'Izin lokasi diperlukan agar anggota grup dapat melihat posisi Anda saat touring berlangsung.',
        openSettings: permission.isPermanentlyDenied || permission.isRestricted,
      );
    }
  }

  Future<void> startTracking(
    String touringId, {
    ValueChanged<String>? onError,
    VoidCallback? onStopped,
    ValueChanged<LocationPositionUpdate>? onPositionUpdate,
    ValueChanged<String>? onUploadState,
  }) async {
    final stopping = stopTracking();
    final generation = _generation;
    await stopping;
    _ensureActive(generation);
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) {
      throw const LocationServiceException(
        'Sesi berakhir. Silakan masuk kembali.',
      );
    }
    final key = '$userId:$touringId';
    final previousOwner = _trackingOwners[key];
    _trackingOwners[key] = this;
    _trackingKey = key;
    try {
      if (previousOwner != null && !identical(previousOwner, this)) {
        await previousOwner.stopTracking();
      }
      _ensureActive(generation);
      _previousPosition = null;
      _headingAnchor = null;
      _lastHeading = 0;
      await requestLocationPermission();
      _ensureActive(generation);
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const LocationServiceException(
          'GPS tidak aktif. Aktifkan layanan lokasi perangkat lalu coba lagi.',
        );
      }
      _ensureActive(generation);

      final touring = await client
          .from('tourings')
          .select('status')
          .eq('id', touringId)
          .single();
      _ensureActive(generation);
      if (touring['status'] != 'RUNNING') {
        throw const LocationServiceException(
          'Tracking hanya tersedia saat touring berlangsung.',
        );
      }
      final member = await client
          .from('touring_participants')
          .select('id')
          .eq('touring_id', touringId)
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .maybeSingle();
      _ensureActive(generation);
      if (member == null) {
        throw const LocationServiceException(
          'Hanya peserta yang disetujui dapat membagikan lokasi.',
        );
      }

      // Generic Android settings otherwise request updates every 5 seconds.
      // The OS may deliver less often; never extrapolate unobserved travel.
      final settings =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 1,
              intervalDuration: const Duration(seconds: 1),
            )
          : const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 1,
            );
      final sender = LatestSampleSender<({Position position, double heading})>(
        send: (sample) => _sendPosition(
          touringId,
          userId,
          sample.position,
          sample.heading,
          generation,
          onStopped,
        ),
        onState: (state) {
          if (generation == _generation) onUploadState?.call(state);
        },
      );
      _sender = sender;
      void acceptPosition(Position position) {
        if (generation != _generation) return;
        if (kDebugMode) {
          debugPrint(
            'route_gps time=${position.timestamp.toUtc().toIso8601String()} '
            'accuracy_m=${position.accuracy.toStringAsFixed(1)}',
          );
        }
        if (!position.accuracy.isFinite ||
            position.accuracy < 0 ||
            position.accuracy > _maximumAcceptedAccuracyMeters ||
            !position.latitude.isFinite ||
            !position.longitude.isFinite ||
            position.latitude.abs() > 90 ||
            position.longitude.abs() > 180) {
          if (kDebugMode) {
            debugPrint(
              'LocationService - posisi DITOLAK (akurasi): '
              'accuracy=${position.accuracy.toStringAsFixed(1)} m > '
              '${_maximumAcceptedAccuracyMeters.toStringAsFixed(0)} m; '
              'posisi/heading/index rute tidak diperbarui',
            );
          }
          return;
        }
        if (kDebugMode) {
          debugPrint(
            'LocationService - posisi LOLOS filter akurasi: '
            'accuracy=${position.accuracy.toStringAsFixed(1)} m',
          );
        }
        final previous = _previousPosition;
        if (previous != null &&
            !position.timestamp.isAfter(previous.timestamp)) {
          return;
        }
        if (previous != null) {
          // Accumulate movement across frequent samples. Comparing only the
          // last 1 m step would otherwise prevent heading updates below 5 m/s.
          final anchor = _headingAnchor ?? previous;
          final distance = Geolocator.distanceBetween(
            anchor.latitude,
            anchor.longitude,
            position.latitude,
            position.longitude,
          );
          if (distance >= _minimumHeadingDistanceMeters) {
            _lastHeading = Geolocator.bearingBetween(
              anchor.latitude,
              anchor.longitude,
              position.latitude,
              position.longitude,
            );
            if (_lastHeading < 0) _lastHeading += 360;
            _headingAnchor = position;
          }
        }
        _headingAnchor ??= position;
        _previousPosition = position;
        final heading = _lastHeading;
        onPositionUpdate?.call(
          LocationPositionUpdate(
            latitude: position.latitude,
            longitude: position.longitude,
            heading: heading,
            accuracy: position.accuracy,
            recordedAt: position.timestamp.toUtc(),
          ),
        );
        sender.add((position: position, heading: heading));
      }

      _subscription = Geolocator.getPositionStream(locationSettings: settings)
          .listen(
            acceptPosition,
            onError: (Object error) {
              onError?.call(
                'Sinyal lokasi terputus. Periksa GPS lalu coba lagi.',
              );
              unawaited(stopTracking());
            },
            cancelOnError: false,
          );
      // Rider yang berhenti juga harus mempunyai sampel GPS segar agar
      // geofence tidak menyamakan lokasi lama dengan kondisi saat ini.
      var heartbeatInFlight = false;
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
        if (generation != _generation || heartbeatInFlight) return;
        heartbeatInFlight = true;
        try {
          final position = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 10),
            ),
          );
          acceptPosition(position);
        } catch (_) {
          // Sampel yang kedaluwarsa tidak digunakan oleh geofence.
        } finally {
          heartbeatInFlight = false;
        }
      });
    } catch (_) {
      if (generation == _generation) await stopTracking();
      rethrow;
    }
  }

  Future<void> _sendPosition(
    String touringId,
    String userId,
    Position position,
    double heading,
    int generation,
    VoidCallback? onStopped,
  ) async {
    if (generation != _generation) return;
    final client = Supabase.instance.client;
    if (client.auth.currentUser?.id != userId) {
      await stopTracking();
      onStopped?.call();
      return;
    }
    final touring = await client
        .from('tourings')
        .select('status')
        .eq('id', touringId)
        .single()
        .timeout(const Duration(seconds: 10));
    if (generation != _generation) return;
    if (touring['status'] != 'RUNNING') {
      await stopTracking();
      onStopped?.call();
      return;
    }
    await client.from('live_positions').upsert({
      'touring_id': touringId,
      'user_id': userId,
      'latitude': position.latitude,
      'longitude': position.longitude,
      'heading': heading,
      'updated_at': position.timestamp.toUtc().toIso8601String(),
    }, onConflict: 'touring_id,user_id');
  }

  Future<void> stopTracking() async {
    _generation++;
    _sender?.close();
    _sender = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final key = _trackingKey;
    _trackingKey = null;
    if (key != null && identical(_trackingOwners[key], this)) {
      _trackingOwners.remove(key);
    }
    final subscription = _subscription;
    _subscription = null;
    _previousPosition = null;
    _headingAnchor = null;
    _lastHeading = 0;
    await subscription?.cancel();
  }
}
