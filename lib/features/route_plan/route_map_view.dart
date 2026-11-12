import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/config/map_config.dart';
import '../live_tracking/route_progress_matcher.dart';
import '../live_tracking/geofence_map_geometry.dart';
import 'route_journey_presentation.dart';

class RouteMapView extends StatefulWidget {
  const RouteMapView({
    super.key,
    required this.checkpoints,
    required this.route,
    this.livePositions = const [],
    this.routeProgressIndex,
    this.routeProgress,
    this.journey,
    this.geofenceCenter,
    this.onMapClick,
    this.onMapCreated,
    this.onRiderTap,
    this.showMyLocation = false,
  });
  final List<Map<String, dynamic>> checkpoints;
  final List<LatLng> route;
  final List<Map<String, dynamic>> livePositions;
  final int? routeProgressIndex;
  final RouteProgress? routeProgress;
  final RouteJourney? journey;
  final LatLng? geofenceCenter;
  final bool showMyLocation;

  /// These exact options are submitted to MapLibre by the render path.
  /// Both polylines share a projected point belonging to the source geometry.
  List<LineOptions> get routeLines {
    if (journey != null) return RouteJourneyPresentation(journey!).lines;
    final progress = routeProgress;
    List<LatLng> traveled = const [];
    List<LatLng> remaining = route;
    if (progress != null &&
        route.length >= 2 &&
        progress.segment >= 0 &&
        progress.segment < route.length - 1) {
      final i = progress.segment;
      final t = progress.fraction.clamp(0.0, 1.0);
      final a = route[i];
      final b = route[i + 1];
      final split = t == 0
          ? a
          : t == 1
          ? b
          : LatLng(
              a.latitude + t * (b.latitude - a.latitude),
              a.longitude + t * (b.longitude - a.longitude),
            );
      traveled = [...route.take(i + 1), if (t > 0) split];
      remaining = [split, ...route.skip(i + (t == 1 ? 2 : 1))];
    } else if (routeProgressIndex != null && route.isNotEmpty) {
      final i = routeProgressIndex!.clamp(0, route.length - 1);
      traveled = route.sublist(0, i + 1);
      remaining = route.sublist(i);
    }
    return [
      if (traveled.length > 1)
        LineOptions(
          geometry: traveled,
          lineColor: '#B0B7BF',
          lineOpacity: 0.55,
          lineWidth: 5,
        ),
      if (remaining.length > 1)
        LineOptions(
          geometry: remaining,
          lineColor: '#1565C0',
          lineOpacity: 1,
          lineWidth: 5,
        ),
    ];
  }

  final ValueChanged<LatLng>? onMapClick;
  final ValueChanged<MapLibreMapController>? onMapCreated;
  final ValueChanged<Map<String, dynamic>>? onRiderTap;

  @override
  State<RouteMapView> createState() => _RouteMapViewState();
}

class _RouteMapViewState extends State<RouteMapView> {
  static final Map<String, Future<Uint8List>> _avatarImageCache = {};
  static final Map<String, Future<Uint8List>> _arrowImageCache = {};

  MapLibreMapController? _controller;
  bool _styleReady = false;
  int _styleEpoch = 0;
  bool _centeredOnLivePosition = false;
  bool _drawing = false;
  List<LatLng>? _drawnRoute;
  RouteProgress? _drawnProgress;
  RouteJourney? _drawnJourney;
  bool _routeDirectionLayer = false;
  bool _geofenceSourceReady = false;
  bool _geofenceFillReady = false;
  bool _geofenceOutlineReady = false;
  LatLng? _drawnGeofenceCenter;
  int? _drawnIndex;
  List<Map<String, dynamic>>? _drawnCheckpoints;
  bool _redrawRequested = false;
  final Set<String> _registeredImageNames = {};
  final Map<String, Symbol> _avatarSymbols = {};
  final Map<String, Symbol> _headingSymbols = {};

  @override
  void didUpdateWidget(covariant RouteMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.checkpoints != widget.checkpoints ||
        oldWidget.route != widget.route ||
        oldWidget.livePositions != widget.livePositions ||
        oldWidget.routeProgressIndex != widget.routeProgressIndex ||
        oldWidget.routeProgress != widget.routeProgress ||
        oldWidget.journey != widget.journey ||
        oldWidget.geofenceCenter != widget.geofenceCenter) {
      _draw();
    }
  }

  void _draw() {
    _redrawRequested = true;
    if (_drawing) return;
    _drawing = true;
    unawaited(_drainDrawQueue());
  }

  Future<void> _drainDrawQueue() async {
    try {
      while (mounted && _styleReady && _redrawRequested) {
        _redrawRequested = false;
        await _drawOnce();
      }
    } finally {
      _drawing = false;
      if (mounted && _styleReady && _redrawRequested) _draw();
    }
  }

  Future<void> _drawOnce() async {
    final controller = _controller;
    if (!_styleReady || controller == null) return;
    final epoch = _styleEpoch;
    try {
      await _drawGeofence(controller);
      if (!_isCurrentStyle(controller, epoch)) return;
      // GPS heartbeat/other riders need not recreate route/checkpoint layers.
      if (_drawnRoute != widget.route ||
          _drawnProgress != widget.routeProgress ||
          _drawnJourney != widget.journey ||
          _drawnIndex != widget.routeProgressIndex) {
        final route = widget.route;
        final progress = widget.routeProgress;
        final index = widget.routeProgressIndex;
        final journey = widget.journey;
        final lines = widget.routeLines;
        await controller.clearLines();
        if (!_isCurrentStyle(controller, epoch)) return;
        for (final options in lines) {
          await controller.addLine(options);
          if (!_isCurrentStyle(controller, epoch)) return;
        }
        if (kDebugMode) {
          final lengths = <String, double>{};
          for (final line in lines) {
            final points = line.geometry!;
            final color = line.lineColor!;
            // White is a halo, not another route range.
            if (color == '#FFFFFF') continue;
            lengths[color] =
                (lengths[color] ?? 0) +
                Iterable<int>.generate(points.length - 1).fold<double>(
                  0,
                  (sum, i) =>
                      sum +
                      RouteProgressMatcher.distance(points[i], points[i + 1]),
                );
          }
          debugPrint(
            'route_render ${jsonEncode({'status': journey?.status.name, 'geometry_id': journey == null ? null : identityHashCode(journey.geometry), 'geometry_m': journey?.geometry.length, 'progress_m': journey?.progress?.meters, 'stage': journey?.activeStage, 'stage_end_m': journey?.activeStage == null ? null : journey!.geometry.stages[journey.activeStage!].end, 'lengths_m': lengths, 'lines': lines.length, 'style_ready': _styleReady, 'style_epoch': epoch})}',
          );
        }
        await _drawRouteDirection(controller, journey);
        if (!_isCurrentStyle(controller, epoch)) return;
        _drawnRoute = route;
        _drawnProgress = progress;
        _drawnJourney = journey;
        _drawnIndex = index;
      }
      if (_drawnCheckpoints != widget.checkpoints) {
        final checkpoints = widget.checkpoints;
        await controller.clearCircles();
        if (!_isCurrentStyle(controller, epoch)) return;
        for (final point in checkpoints) {
          if (!mounted) return;
          await controller.addCircle(
            CircleOptions(
              geometry: LatLng(
                (point['latitude'] as num).toDouble(),
                (point['longitude'] as num).toDouble(),
              ),
              circleColor: _markerColor(point['tipe']?.toString()),
              circleRadius: 8,
              circleStrokeColor: '#FFFFFF',
              circleStrokeWidth: 2,
            ),
          );
          if (!_isCurrentStyle(controller, epoch)) return;
        }
        _drawnCheckpoints = checkpoints;
      }
      if (widget.livePositions.isNotEmpty) {
        await controller.setSymbolIconAllowOverlap(true);
      }
      final activeUserIds = widget.livePositions
          .map((participant) => participant['user_id']?.toString())
          .whereType<String>()
          .toSet();
      for (final userId
          in _avatarSymbols.keys
              .where((id) => !activeUserIds.contains(id))
              .toList()) {
        await controller.removeSymbol(_avatarSymbols.remove(userId)!);
        final headingSymbol = _headingSymbols.remove(userId);
        if (headingSymbol != null) await controller.removeSymbol(headingSymbol);
      }
      for (final participant in widget.livePositions) {
        if (!mounted) return;
        final location = LatLng(
          (participant['latitude'] as num).toDouble(),
          (participant['longitude'] as num).toDouble(),
        );
        final isLeader = participant['is_leader'] == true;
        final isSweeper = participant['is_sweeper'] == true;
        final stale = participant['is_stale'] == true;
        final markerColor = stale
            ? '#9E9E9E'
            : isLeader
            ? '#E53935'
            : isSweeper
            ? '#1976D2'
            : '#757575';
        final role = isLeader
            ? 'Leader'
            : isSweeper
            ? 'Sweeper'
            : 'Member';
        final userId =
            participant['user_id']?.toString() ??
            '${participant['latitude']}_${participant['longitude']}';
        final name = participant['nama']?.toString().trim() ?? 'Peserta';
        final photoUrl = participant['foto_profil_url']?.toString().trim();
        final avatarCacheKey = '$userId|$photoUrl|$name|$markerColor';
        final avatarImageName =
            'rider-avatar-${avatarCacheKey.hashCode.toUnsigned(32)}';
        final arrowImageName = 'rider-arrow-${markerColor.substring(1)}';
        final avatarBytes = await _cachedAvatar(
          cacheKey: avatarCacheKey,
          photoUrl: photoUrl,
          name: name,
          colorHex: markerColor,
        );
        final arrowBytes = await _cachedArrow(markerColor);
        if (!mounted) return;
        await _registerImage(controller, avatarImageName, avatarBytes);
        await _registerImage(controller, arrowImageName, arrowBytes);
        final rawHeading = (participant['heading'] as num?)?.toDouble() ?? 0;
        final heading = rawHeading.isFinite ? rawHeading % 360 : 0.0;
        final avatarOptions = SymbolOptions(
          geometry: location,
          iconImage: avatarImageName,
          iconSize: 0.5,
          iconAnchor: 'center',
          iconOpacity: stale ? 0.45 : 1,
          textField: stale ? '$role • Lokasi terakhir' : role,
          textSize: 13,
          textColor: markerColor,
          textHaloColor: '#FFFFFF',
          textHaloWidth: 2,
          textOffset: const Offset(0, 2.8),
        );
        final headingOptions = SymbolOptions(
          geometry: location,
          iconImage: arrowImageName,
          iconSize: 0.65,
          iconOpacity: stale ? 0.35 : 1,
          iconAnchor: 'center',
          // MapLibre memakai pixel untuk iconOffset. Jarak ini menempatkan
          // panah di atas avatar 64 px, bukan di balik bagian tengahnya.
          iconOffset: const Offset(0, -46),
          iconRotate: heading,
        );
        final avatarSymbol = _avatarSymbols[userId];
        if (avatarSymbol == null) {
          _avatarSymbols[userId] = await controller.addSymbol(avatarOptions);
        } else {
          await controller.updateSymbol(avatarSymbol, avatarOptions);
        }
        final headingSymbol = _headingSymbols[userId];
        if (headingSymbol == null) {
          // Ditambahkan setelah avatar agar layer anotasi panah berada di atas.
          _headingSymbols[userId] = await controller.addSymbol(headingOptions);
        } else {
          await controller.updateSymbol(headingSymbol, headingOptions);
        }
      }
      if (!_centeredOnLivePosition &&
          widget.checkpoints.isEmpty &&
          widget.livePositions.isNotEmpty) {
        final first = widget.livePositions.first;
        await controller.animateCamera(
          CameraUpdate.newLatLng(
            LatLng(
              (first['latitude'] as num).toDouble(),
              (first['longitude'] as num).toDouble(),
            ),
          ),
        );
        _centeredOnLivePosition = true;
      }
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint(
          'route_render_failed ${jsonEncode({'style_epoch': epoch, 'current_style_epoch': _styleEpoch, 'reason': error.runtimeType.toString()})}',
        );
        debugPrintStack(stackTrace: stackTrace);
      }
      // Kegagalan render peta tidak boleh menutup halaman.
    }
  }

  Future<void> _drawGeofence(MapLibreMapController controller) async {
    final center = widget.geofenceCenter;
    if (!_geofenceSourceReady && center == null) return;
    if (_geofenceOutlineReady && center == _drawnGeofenceCenter) return;
    final epoch = _styleEpoch;
    const source = 'leader-geofence-source';
    try {
      final data = geofenceAreaGeoJson(center);
      if (!_geofenceSourceReady) {
        await controller.addGeoJsonSource(source, data);
        if (!_isCurrentStyle(controller, epoch)) return;
        _geofenceSourceReady = true;
      } else {
        await controller.setGeoJsonSource(source, data);
        if (!_isCurrentStyle(controller, epoch)) return;
      }
      final below = controller.lineManager?.layerIds.firstOrNull;
      if (!_geofenceFillReady) {
        await controller.addFillLayer(
          source,
          'leader-geofence-fill',
          const FillLayerProperties(fillColor: '#00ACC1', fillOpacity: 0.08),
          belowLayerId: below,
          enableInteraction: false,
        );
        if (!_isCurrentStyle(controller, epoch)) return;
        _geofenceFillReady = true;
      }
      if (!_geofenceOutlineReady) {
        await controller.addLineLayer(
          source,
          'leader-geofence-outline',
          const LineLayerProperties(
            lineColor: '#00ACC1',
            lineWidth: 2,
            lineOpacity: 0.8,
          ),
          belowLayerId: below,
          enableInteraction: false,
        );
        if (!_isCurrentStyle(controller, epoch)) return;
        _geofenceOutlineReady = true;
      }
      _drawnGeofenceCenter = center;
    } catch (error) {
      // A failed overlay must not prevent route/participant rendering.
      if (kDebugMode) debugPrint('geofence_render_failed $error');
    }
  }

  Future<void> _drawRouteDirection(
    MapLibreMapController controller,
    RouteJourney? journey,
  ) async {
    final epoch = _styleEpoch;
    final direction = journey == null
        ? null
        : RouteJourneyPresentation(journey).direction;
    const source = 'active-route-direction-source';
    final collection = <String, dynamic>{
      'type': 'FeatureCollection',
      'features': [
        if (direction != null)
          {
            'type': 'Feature',
            'properties': {'bearing': direction.bearing},
            'geometry': {
              'type': 'Point',
              'coordinates': [
                direction.position.longitude,
                direction.position.latitude,
              ],
            },
          },
      ],
    };
    if (_routeDirectionLayer) {
      await controller.setGeoJsonSource(source, collection);
    } else if (direction != null) {
      const image = 'active-route-direction';
      await _registerImage(controller, image, await _cachedArrow('#1565C0'));
      if (!_isCurrentStyle(controller, epoch)) return;
      await controller.addGeoJsonSource(source, collection);
      if (!_isCurrentStyle(controller, epoch)) return;
      await controller.addSymbolLayer(
        source,
        'active-route-direction-layer',
        const SymbolLayerProperties(
          iconImage: image,
          iconSize: 0.45,
          iconAnchor: 'center',
          iconRotate: ['get', 'bearing'],
          iconRotationAlignment: 'map',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
        enableInteraction: false,
      );
      if (!_isCurrentStyle(controller, epoch)) return;
      _routeDirectionLayer = true;
    }
  }

  Future<void> _registerImage(
    MapLibreMapController controller,
    String name,
    Uint8List bytes,
  ) async {
    final epoch = _styleEpoch;
    if (!_registeredImageNames.contains(name)) {
      await controller.addImage(name, bytes);
      if (!_isCurrentStyle(controller, epoch)) return;
      _registeredImageNames.add(name);
      debugPrint(
        'RouteMapView: addImage berhasil name=$name bytes=${bytes.length}',
      );
    }
  }

  bool _isCurrentStyle(MapLibreMapController controller, int epoch) =>
      mounted &&
      _styleReady &&
      identical(_controller, controller) &&
      epoch == _styleEpoch;

  Future<Uint8List> _cachedAvatar({
    required String cacheKey,
    required String? photoUrl,
    required String name,
    required String colorHex,
  }) {
    if (_avatarImageCache.length > 256) _avatarImageCache.clear();
    return _avatarImageCache.putIfAbsent(
      cacheKey,
      () => _buildAvatarImage(
        photoUrl: photoUrl,
        name: name,
        color: _colorFromHex(colorHex),
      ),
    );
  }

  Future<Uint8List> _cachedArrow(String colorHex) {
    return _arrowImageCache.putIfAbsent(
      colorHex,
      () => _buildArrowImage(_colorFromHex(colorHex)),
    );
  }

  static Color _colorFromHex(String value) =>
      Color(0xFF000000 | int.parse(value.substring(1), radix: 16));

  static Future<Uint8List> _buildAvatarImage({
    required String? photoUrl,
    required String name,
    required Color color,
  }) async {
    const size = 128.0;
    const borderWidth = 10.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(size / 2, size / 2);
    canvas.drawCircle(center, size / 2, Paint()..color = Colors.white);
    canvas.drawCircle(
      center,
      size / 2 - 2,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth,
    );
    final innerRadius = size / 2 - borderWidth;
    ui.Image? photo;
    if (photoUrl != null && photoUrl.isNotEmpty) {
      try {
        final response = await http
            .get(Uri.parse(photoUrl))
            .timeout(const Duration(seconds: 10));
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final codec = await ui.instantiateImageCodec(response.bodyBytes);
          photo = (await codec.getNextFrame()).image;
          codec.dispose();
        }
      } catch (error) {
        debugPrint('RouteMapView: foto profil gagal dimuat: $error');
      }
    }
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: innerRadius)),
    );
    if (photo != null) {
      final sourceSize = min(photo.width, photo.height).toDouble();
      final source = Rect.fromLTWH(
        (photo.width - sourceSize) / 2,
        (photo.height - sourceSize) / 2,
        sourceSize,
        sourceSize,
      );
      final target = Rect.fromCircle(center: center, radius: innerRadius);
      canvas.drawImageRect(photo, source, target, Paint());
      photo.dispose();
    } else {
      canvas.drawCircle(center, innerRadius, Paint()..color = color);
      final initial = name.isEmpty ? 'P' : name.substring(0, 1).toUpperCase();
      final painter = TextPainter(
        text: TextSpan(
          text: initial,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 52,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
      );
    }
    canvas.restore();
    final image = await recorder.endRecording().toImage(
      size.toInt(),
      size.toInt(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) throw StateError('Gagal membuat ikon avatar.');
    return data.buffer.asUint8List();
  }

  static Future<Uint8List> _buildArrowImage(Color color) async {
    const size = 64.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final path = Path()
      ..moveTo(size / 2, 3)
      ..lineTo(size - 8, size - 8)
      ..lineTo(size / 2, size - 19)
      ..lineTo(8, size - 8)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(path, Paint()..color = color);
    final image = await recorder.endRecording().toImage(
      size.toInt(),
      size.toInt(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) throw StateError('Gagal membuat ikon arah.');
    return data.buffer.asUint8List();
  }

  String _markerColor(String? type) => switch (type) {
    'rest_area' => '#FB8C00',
    'checkpoint' => '#8E24AA',
    'tujuan' => '#D32F2F',
    _ => '#2E7D32',
  };

  @override
  Widget build(BuildContext context) {
    final center = widget.checkpoints.isNotEmpty
        ? LatLng(
            (widget.checkpoints.first['latitude'] as num).toDouble(),
            (widget.checkpoints.first['longitude'] as num).toDouble(),
          )
        : widget.livePositions.isNotEmpty
        ? LatLng(
            (widget.livePositions.first['latitude'] as num).toDouble(),
            (widget.livePositions.first['longitude'] as num).toDouble(),
          )
        : const LatLng(-6.2, 106.8166);
    return MapLibreMap(
      styleString: MapConfig.styleUrl,
      myLocationEnabled: widget.showMyLocation,
      trackCameraPosition: false,
      initialCameraPosition: CameraPosition(target: center, zoom: 11),
      onMapCreated: (controller) {
        _controller = controller;
        controller.onSymbolTapped.add((symbol) {
          final userId =
              _avatarSymbols.entries
                  .where((entry) => entry.value.id == symbol.id)
                  .map((entry) => entry.key)
                  .firstOrNull ??
              _headingSymbols.entries
                  .where((entry) => entry.value.id == symbol.id)
                  .map((entry) => entry.key)
                  .firstOrNull;
          final row = widget.livePositions
              .where((row) => row['user_id'] == userId)
              .firstOrNull;
          if (row != null) widget.onRiderTap?.call(row);
        });
        widget.onMapCreated?.call(controller);
      },
      onStyleLoadedCallback: () {
        _styleEpoch++;
        _drawnRoute = null;
        _drawnProgress = null;
        _drawnJourney = null;
        _routeDirectionLayer = false;
        _geofenceSourceReady = false;
        _geofenceFillReady = false;
        _geofenceOutlineReady = false;
        _drawnGeofenceCenter = null;
        _drawnIndex = null;
        _drawnCheckpoints = null;
        _registeredImageNames.clear();
        _avatarSymbols.clear();
        _headingSymbols.clear();
        _styleReady = true;
        _draw();
      },
      onMapClick: (Point<double> point, LatLng coordinates) {
        debugPrint('MapLibre onMapClick: $point, $coordinates');
        if (!_styleReady) {
          debugPrint('MapLibre: style peta belum siap.');
          return;
        }
        widget.onMapClick?.call(coordinates);
      },
    );
  }
}
