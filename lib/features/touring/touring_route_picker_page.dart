import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../route_plan/place_search_service.dart';
import '../route_plan/route_map_view.dart';
import '../route_plan/route_service.dart';
import 'place_search_page.dart';

typedef TouringRouteSelection = ({
  LatLng start,
  LatLng destination,
  String startLabel,
  String destinationLabel,
});

class TouringRoutePickerPage extends StatefulWidget {
  const TouringRoutePickerPage({
    super.key,
    this.start,
    this.destination,
    this.startLabel = '',
    this.destinationLabel = '',
  });
  final LatLng? start;
  final LatLng? destination;
  final String startLabel;
  final String destinationLabel;
  @override
  State<TouringRoutePickerPage> createState() => _TouringRoutePickerPageState();
}

class _TouringRoutePickerPageState extends State<TouringRoutePickerPage> {
  LatLng? _start;
  LatLng? _destination;
  LatLng? _position;
  late String _startLabel;
  late String _destinationLabel;
  bool _selectStart = true;
  bool _locating = false;
  bool _showMyLocation = false;
  bool _routing = false;
  RouteResult? _route;
  int _selectionVersion = 0;
  MapLibreMapController? _controller;

  @override
  void initState() {
    super.initState();
    _start = widget.start;
    _destination = widget.destination;
    _startLabel = widget.startLabel;
    _destinationLabel = widget.destinationLabel;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _myLocation(center: _start == null && _destination == null);
      _previewRoute();
    });
  }

  String _coordinates(LatLng point) =>
      '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';

  Future<void> _center(LatLng point) async {
    try {
      await _controller?.animateCamera(CameraUpdate.newLatLngZoom(point, 15));
    } catch (_) {
      /* The map may be closing or its style still loading. */
    }
  }

  void _choose(bool start, LatLng point, String label) {
    setState(() {
      _selectionVersion++;
      if (start) {
        _start = point;
        _startLabel = label;
        _selectStart = false;
      } else {
        _destination = point;
        _destinationLabel = label;
      }
    });
    _previewRoute();
  }

  Future<void> _search(bool start) async {
    final result = await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(
        builder: (_) => PlaceSearchPage(
          title: start ? 'Cari titik awal' : 'Cari tujuan',
          focus: _position ?? _start,
        ),
      ),
    );
    if (!mounted || result == null) return;
    _choose(start, result.point, result.label);
    await _center(result.point);
  }

  Future<void> _previewRoute() async {
    final version = _selectionVersion;
    final start = _start;
    final destination = _destination;
    setState(() {
      _route = null;
      _routing = start != null && destination != null;
    });
    if (start == null || destination == null) return;
    final route = await const RouteService().routeFor([start, destination]);
    if (!mounted || version != _selectionVersion) return;
    setState(() {
      _route = route;
      _routing = false;
    });
  }

  Future<void> _myLocation({
    bool useAsStart = false,
    bool center = true,
  }) async {
    if (_locating) return;
    final version = _selectionVersion;
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('GPS tidak aktif');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        throw StateError('Izin lokasi diperlukan');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      final point = LatLng(position.latitude, position.longitude);
      setState(() {
        _position = point;
        _showMyLocation = true;
      });
      // A pending GPS request must not overwrite a newer manual selection.
      if (useAsStart && version == _selectionVersion) {
        _choose(true, point, 'Lokasi saya (${_coordinates(point)})');
        if (center) await _center(point);
      } else if (center && version == _selectionVersion) {
        await _center(point);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Lokasi tidak tersedia. Aktifkan GPS dan izinkan lokasi. Pencarian dan pilih di peta tetap bisa digunakan.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Widget _locationField(bool start) {
    final point = start ? _start : _destination;
    final label = start ? _startLabel : _destinationLabel;
    return ListTile(
      dense: true,
      leading: Icon(
        Icons.location_on,
        color: start ? Colors.green : Colors.red,
      ),
      title: Text(start ? 'Titik awal' : 'Lokasi tujuan'),
      subtitle: Text(
        point == null
            ? 'Cari tempat atau alamat'
            : label.isEmpty
            ? _coordinates(point)
            : label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.search),
      onTap: () => _search(start),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Tentukan rute touring'),
      actions: [
        IconButton(
          tooltip: 'Pusatkan lokasi saya',
          onPressed: _locating ? null : () => _myLocation(),
          icon: const Icon(Icons.my_location),
        ),
      ],
    ),
    body: Column(
      children: [
        _locationField(true),
        _locationField(false),
        TextButton.icon(
          onPressed: _locating ? null : () => _myLocation(useAsStart: true),
          icon: const Icon(Icons.my_location),
          label: Text(
            _locating
                ? 'Mencari lokasi Anda…'
                : 'Gunakan lokasi saya sebagai titik awal',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Awal')),
                    ButtonSegment(value: false, label: Text('Tujuan')),
                  ],
                  selected: {_selectStart},
                  onSelectionChanged: (v) =>
                      setState(() => _selectStart = v.single),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            _selectStart
                ? 'Ketuk peta untuk menentukan titik awal.'
                : 'Ketuk peta untuk menentukan tujuan.',
          ),
        ),
        Expanded(
          child: RouteMapView(
            showMyLocation: _showMyLocation,
            checkpoints: [
              if (_start != null)
                {
                  'latitude': _start!.latitude,
                  'longitude': _start!.longitude,
                  'tipe': 'waypoint',
                },
              if (_destination != null)
                {
                  'latitude': _destination!.latitude,
                  'longitude': _destination!.longitude,
                  'tipe': 'tujuan',
                },
            ],
            route: _route?.usesRoads == true ? _route!.coordinates : const [],
            onMapCreated: (c) {
              _controller = c;
              if (_start == null && _destination == null && _position != null) {
                _center(_position!);
              }
            },
            onMapClick: (point) =>
                _choose(_selectStart, point, _coordinates(point)),
          ),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_routing) const LinearProgressIndicator(),
            if (_route != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  !_route!.usesRoads
                      ? 'Pratinjau rute belum tersedia. Titik tetap dapat digunakan.'
                      : '${((_route!.distanceMeters ?? 0) / 1000).toStringAsFixed(1)} km • Estimasi ${((_route!.durationSeconds ?? 0) / 60).ceil()} menit',
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _start == null || _destination == null
                    ? null
                    : () => Navigator.pop<TouringRouteSelection>(context, (
                        start: _start!,
                        destination: _destination!,
                        startLabel: _startLabel,
                        destinationLabel: _destinationLabel,
                      )),
                child: const Text('Gunakan kedua titik'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
