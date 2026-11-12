import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:printing/printing.dart';
import 'package:screenshot/screenshot.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/core/config/map_config.dart';
import 'package:liverride/features/route_plan/route_service.dart';

import 'pdf_export_service.dart';

class ExportPdfPage extends StatefulWidget {
  const ExportPdfPage({super.key, required this.touringId});

  final String touringId;

  @override
  State<ExportPdfPage> createState() => _ExportPdfPageState();
}

class _ExportPdfPageState extends State<ExportPdfPage> {
  final _pdfService = const PdfExportService();
  final _routeService = const RouteService();
  final _screenshotController = ScreenshotController();
  Uint8List? _pdfBytes;
  String _fileName = 'laporan-touring.pdf';
  bool _loading = true;
  bool _showSnapshotMap = false;
  bool _snapshotStarted = false;
  String _loadingMessage = 'Memuat data touring...';
  String? _error;
  TouringPdfData? _pendingData;
  List<Map<String, dynamic>> _checkpoints = const [];
  List<LatLng> _route = const [];
  MapLibreMapController? _mapController;
  Timer? _mapTimeout;
  int _mapAttempt = 0;
  bool _canExportWithoutMap = false;

  @override
  void initState() {
    super.initState();
    unawaited(_prepareExport());
  }

  Future<void> _prepareExport() async {
    _mapTimeout?.cancel();
    _mapAttempt++;
    setState(() {
      _loading = true;
      _showSnapshotMap = false;
      _snapshotStarted = false;
      _loadingMessage = 'Memuat data touring...';
      _error = null;
      _pendingData = null;
      _canExportWithoutMap = false;
    });
    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final participant = await client
          .from('touring_participants')
          .select('id')
          .eq('touring_id', widget.touringId)
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .maybeSingle();
      if (participant == null) throw StateError('Bukan peserta touring');
      final touring = await client
          .from('tourings')
          .select(
            'nama_perjalanan, titik_awal, titik_tujuan, status, total_jarak_meter, total_durasi_detik, started_at, completed_at',
          )
          .eq('id', widget.touringId)
          .single();
      if (touring['status'] != 'COMPLETED') {
        throw StateError('Touring belum selesai');
      }
      final photoRows = await client
          .from('touring_photos')
          .select('foto_url, created_at')
          .eq('touring_id', widget.touringId)
          .order('created_at')
          .limit(4);
      if (photoRows.isEmpty) throw StateError('Minimal satu foto diperlukan');
      final checkpoints = await client
          .from('checkpoints')
          .select('nama_titik, tipe, urutan, latitude, longitude')
          .eq('touring_id', widget.touringId)
          .order('urutan', ascending: true);
      final photos = <Uint8List>[];
      for (final photo in photoRows) {
        final url = photo['foto_url']?.toString();
        if (url == null || url.isEmpty) continue;
        final response = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          throw StateError('Salah satu foto tidak dapat diunduh');
        }
        photos.add(response.bodyBytes);
      }
      if (photos.isEmpty) throw StateError('Foto dokumentasi tidak tersedia');
      final checkpointPoints = checkpoints
          .map(
            (point) => LatLng(
              (point['latitude'] as num).toDouble(),
              (point['longitude'] as num).toDouble(),
            ),
          )
          .toList();
      final routeResult = await _routeService.routeFor(checkpointPoints);
      final data = TouringPdfData(
        startPoint: touring['titik_awal']?.toString() ?? '-',
        destination: touring['titik_tujuan']?.toString() ?? '-',
        distanceMeters: (touring['total_jarak_meter'] as num?)?.toDouble(),
        startedAt: DateTime.tryParse(touring['started_at']?.toString() ?? ''),
        completedAt: DateTime.tryParse(
          touring['completed_at']?.toString() ?? '',
        ),
        photos: photos,
        checkpointNames: checkpoints
            .map((row) => row['nama_titik']?.toString() ?? 'Titik')
            .toList(),
      );
      final name = touring['nama_perjalanan']?.toString() ?? 'touring';
      if (!mounted) return;
      _fileName = '${_safeFileName(name)}.pdf';
      _pendingData = data;
      _checkpoints = List<Map<String, dynamic>>.from(checkpoints);
      _route = routeResult.coordinates;
      if (checkpoints.isEmpty) {
        await _finishPdf(null);
      } else {
        final attempt = _mapAttempt;
        _mapTimeout = Timer(const Duration(seconds: 25), () {
          if (!mounted || attempt != _mapAttempt) return;
          _mapAttempt++;
          _showError(
            'Peta belum selesai dimuat dalam 25 detik. Coba lagi atau buat PDF tanpa peta.',
            allowWithoutMap: true,
          );
        });
        setState(() {
          _loadingMessage = 'Menyiapkan peta rute...';
          _showSnapshotMap = true;
        });
      }
    } on StateError catch (error) {
      _showError(error.message);
    } catch (error, stackTrace) {
      debugPrint('Persiapan ekspor PDF gagal: $error');
      debugPrintStack(stackTrace: stackTrace);
      _showError('Gagal membuat PDF. Silakan periksa koneksi lalu coba lagi.');
    }
  }

  bool _isSnapshotActive(int attempt) =>
      mounted && attempt == _mapAttempt && _showSnapshotMap;

  Future<void> _onMapStyleLoaded(int attempt) async {
    if (!_isSnapshotActive(attempt) || _snapshotStarted) return;
    _snapshotStarted = true;
    final controller = _mapController;
    if (controller == null) {
      return;
    }
    Uint8List? snapshot;
    try {
      if (_route.length > 1) {
        await controller.addLine(
          LineOptions(
            geometry: _route,
            lineColor: '#0066FF',
            lineWidth: 7,
            lineOpacity: 0.95,
          ),
        );
      }
      for (var index = 0; index < _checkpoints.length; index++) {
        if (!_isSnapshotActive(attempt)) return;
        final point = _checkpoints[index];
        final location = LatLng(
          (point['latitude'] as num).toDouble(),
          (point['longitude'] as num).toDouble(),
        );
        final markerColor = index == 0
            ? '#16A34A'
            : index == _checkpoints.length - 1
            ? '#DC2626'
            : _markerColor(point['tipe']?.toString());
        await controller.addCircle(
          CircleOptions(
            geometry: location,
            circleColor: markerColor,
            circleRadius: 10,
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 3,
          ),
        );
        try {
          await controller.addSymbol(
            SymbolOptions(
              geometry: location,
              textField: point['urutan']?.toString() ?? '',
              textColor: '#FFFFFF',
              textHaloColor: '#000000',
              textHaloWidth: 1,
              textSize: 12,
            ),
          );
        } catch (error) {
          debugPrint('Label urutan checkpoint gagal digambar: $error');
        }
      }
      await _fitRoute(controller);
      // Beri waktu untuk tile, garis rute, dan marker menggambar ulang setelah
      // kamera berpindah ke bounds rute.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      if (!_isSnapshotActive(attempt)) return;
      try {
        await controller.waitUntilMapTilesAreLoaded().timeout(
          const Duration(seconds: 15),
        );
      } catch (error) {
        debugPrint(
          'Menunggu seluruh tile melewati batas waktu; '
          'snapshot native tetap dicoba: $error',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!_isSnapshotActive(attempt)) return;
      snapshot = await controller
          .takeSnapshot(width: 1200, height: 300)
          .timeout(const Duration(seconds: 15));
      if (snapshot.isEmpty) snapshot = null;
      debugPrint(
        snapshot == null
            ? 'Snapshot native MapLibre kosong.'
            : 'Snapshot native MapLibre berhasil: ${snapshot.length} byte.',
      );
    } catch (error, stackTrace) {
      if (!_isSnapshotActive(attempt)) return;
      debugPrint('Snapshot native MapLibre gagal: $error');
      debugPrintStack(stackTrace: stackTrace);
      try {
        snapshot = await _screenshotController.capture(
          delay: const Duration(milliseconds: 500),
          pixelRatio: 2,
        );
        if (snapshot?.isEmpty ?? true) snapshot = null;
        debugPrint(
          snapshot == null
              ? 'Fallback package screenshot kosong.'
              : 'Fallback package screenshot berhasil: ${snapshot.length} byte.',
        );
      } catch (fallbackError) {
        debugPrint('Fallback package screenshot gagal: $fallbackError');
        snapshot = null;
      }
    }
    if (!_isSnapshotActive(attempt)) return;
    if (snapshot == null) {
      _mapAttempt++;
      _showError(
        'Gambar peta tidak berhasil dibuat. Coba lagi atau buat PDF tanpa peta.',
        allowWithoutMap: true,
      );
      return;
    }
    await _finishPdf(snapshot);
  }

  Future<void> _fitRoute(MapLibreMapController controller) async {
    final checkpointPoints = _checkpoints
        .map(
          (point) => LatLng(
            (point['latitude'] as num).toDouble(),
            (point['longitude'] as num).toDouble(),
          ),
        )
        .toList();
    final points = <LatLng>[..._route, ...checkpointPoints];
    if (points.length < 2) return;
    var minLatitude = points.first.latitude;
    var maxLatitude = points.first.latitude;
    var minLongitude = points.first.longitude;
    var maxLongitude = points.first.longitude;
    for (final point in points.skip(1)) {
      if (point.latitude < minLatitude) minLatitude = point.latitude;
      if (point.latitude > maxLatitude) maxLatitude = point.latitude;
      if (point.longitude < minLongitude) minLongitude = point.longitude;
      if (point.longitude > maxLongitude) maxLongitude = point.longitude;
    }
    if (minLatitude == maxLatitude && minLongitude == maxLongitude) {
      debugPrint(
        'Export PDF: bounds dilewati karena semua koordinat identik '
        '($minLatitude, $minLongitude).',
      );
      return;
    }
    debugPrint(
      'Export PDF: fit bounds southwest=($minLatitude, $minLongitude), '
      'northeast=($maxLatitude, $maxLongitude), '
      'routePoints=${_route.length}, checkpoints=${checkpointPoints.length}',
    );
    await controller.moveCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLatitude, minLongitude),
          northeast: LatLng(maxLatitude, maxLongitude),
        ),
        left: 60,
        top: 60,
        right: 60,
        bottom: 60,
      ),
    );
    debugPrint('Export PDF: kamera berhasil diposisikan ke seluruh rute.');
  }

  Future<void> _finishPdf(Uint8List? routeMapImage) async {
    _mapTimeout?.cancel();
    _mapAttempt++;
    final data = _pendingData;
    if (data == null) {
      _showError('Data touring tidak tersedia.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _canExportWithoutMap = false;
      _showSnapshotMap = false;
      _mapController = null;
      _loadingMessage = 'Membuat PDF...';
    });
    try {
      final bytes = await _pdfService.generateTouringPoster(
        TouringPdfData(
          startPoint: data.startPoint,
          destination: data.destination,
          distanceMeters: data.distanceMeters,
          startedAt: data.startedAt,
          completedAt: data.completedAt,
          photos: data.photos,
          checkpointNames: data.checkpointNames,
          routeMapImage: routeMapImage,
        ),
      );
      if (!mounted) return;
      setState(() {
        _pdfBytes = bytes;
        _loading = false;
        _showSnapshotMap = false;
        _mapController = null;
      });
    } catch (error, stackTrace) {
      debugPrint('Generate PDF gagal: $error');
      debugPrintStack(stackTrace: stackTrace);
      _showError('Gagal membuat PDF. Silakan coba lagi.');
    }
  }

  void _showError(String message, {bool allowWithoutMap = false}) {
    _mapTimeout?.cancel();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _showSnapshotMap = false;
      _mapController = null;
      _error = message;
      _canExportWithoutMap = allowWithoutMap && _pendingData != null;
    });
  }

  String _markerColor(String? type) => switch (type) {
    'rest_area' => '#FB8C00',
    'checkpoint' => '#8E24AA',
    'tujuan' => '#D32F2F',
    _ => '#2E7D32',
  };

  String _safeFileName(String value) {
    final sanitized = value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return sanitized.isEmpty ? 'laporan-touring' : 'touring-$sanitized';
  }

  Future<void> _share() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    try {
      await Printing.sharePdf(bytes: bytes, filename: _fileName);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF gagal dibagikan. Coba lagi.')),
        );
      }
    }
  }

  Widget _buildSnapshotMap() {
    final first = _checkpoints.first;
    final attempt = _mapAttempt;
    return Screenshot(
      controller: _screenshotController,
      child: MapLibreMap(
        key: ValueKey(attempt),
        styleString: MapConfig.styleUrl,
        initialCameraPosition: CameraPosition(
          target: LatLng(
            (first['latitude'] as num).toDouble(),
            (first['longitude'] as num).toDouble(),
          ),
          zoom: 11,
        ),
        onMapCreated: (controller) {
          if (_isSnapshotActive(attempt)) _mapController = controller;
        },
        onStyleLoadedCallback: () => unawaited(_onMapStyleLoaded(attempt)),
      ),
    );
  }

  @override
  void dispose() {
    _mapTimeout?.cancel();
    _mapAttempt++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ekspor Laporan PDF'),
        actions: [
          if (_pdfBytes != null)
            IconButton(
              tooltip: 'Bagikan PDF',
              onPressed: _share,
              icon: const Icon(Icons.share_outlined),
            ),
        ],
      ),
      body: _loading
          ? Stack(
              fit: StackFit.expand,
              children: [
                if (_showSnapshotMap) _buildSnapshotMap(),
                ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text(_loadingMessage),
                      ],
                    ),
                  ),
                ),
              ],
            )
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.picture_as_pdf_outlined, size: 52),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _prepareExport,
                      child: const Text('Coba lagi'),
                    ),
                    if (_canExportWithoutMap)
                      TextButton(
                        onPressed: () => _finishPdf(null),
                        child: const Text('Buat PDF tanpa peta'),
                      ),
                  ],
                ),
              ),
            )
          : PdfPreview(
              build: (_) async => _pdfBytes!,
              pdfFileName: _fileName,
              canChangePageFormat: false,
              canChangeOrientation: false,
              allowSharing: true,
              allowPrinting: true,
            ),
    );
  }
}
