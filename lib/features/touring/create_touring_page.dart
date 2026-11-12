import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../route_plan/route_service.dart';
import 'touring_common.dart';
import 'touring_creation.dart';
import 'touring_detail_page.dart';
import 'touring_route_picker_page.dart';

class CreateTouringPage extends StatefulWidget {
  const CreateTouringPage({super.key, required this.groupId});
  final String groupId;
  @override
  State<CreateTouringPage> createState() => _CreateTouringPageState();
}

class _CreateTouringPageState extends State<CreateTouringPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _start = TextEditingController();
  final _destination = TextEditingController();
  final _quota = TextEditingController();
  final _creation = TouringCreation();
  DateTime? _date;
  LatLng? _startPoint;
  LatLng? _destinationPoint;
  RouteResult? _route;
  int _step = 0;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _start.dispose();
    _destination.dispose();
    _quota.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final value = await showDatePicker(
      context: context,
      initialDate: _date ?? today,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 10),
    );
    if (mounted && value != null) setState(() => _date = value);
  }

  Future<void> _pickRoute() async {
    final value = await Navigator.of(context).push<TouringRouteSelection>(
      MaterialPageRoute(
        builder: (_) => TouringRoutePickerPage(
          start: _startPoint,
          destination: _destinationPoint,
          startLabel: _start.text,
          destinationLabel: _destination.text,
        ),
      ),
    );
    if (value == null || !mounted) return;
    setState(() {
      _startPoint = value.start;
      _start.text = value.startLabel;
      _destination.text = value.destinationLabel;
      _destinationPoint = value.destination;
      _loading = true;
      _error = null;
    });
    final route = await const RouteService().routeFor([
      value.start,
      value.destination,
    ]);
    if (mounted) {
      setState(() {
        _route = route;
        _loading = false;
      });
    }
  }

  void _next() {
    if (!_form.currentState!.validate()) return;
    if (_step == 0 && _date == null) {
      setState(() => _error = 'Pilih tanggal touring.');
      return;
    }
    if (_step == 1 && (_startPoint == null || _destinationPoint == null)) {
      setState(() => _error = 'Pilih titik awal dan tujuan di peta.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _step++;
      _error = null;
    });
  }

  Future<void> _create() async {
    if (_loading ||
        _date == null ||
        _startPoint == null ||
        _destinationPoint == null) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = await _creation.save(
        client: Supabase.instance.client,
        groupId: widget.groupId,
        information: {
          'nama_perjalanan': _name.text.trim(),
          'titik_awal': _start.text.trim(),
          'titik_tujuan': _destination.text.trim(),
          'tanggal': touringDate(_date!),
          'kuota_peserta': int.parse(_quota.text),
          if (_route?.distanceMeters != null)
            'total_jarak_meter': _route!.distanceMeters,
          if (_route?.durationSeconds != null)
            'total_durasi_detik': _route!.durationSeconds,
        },
        start: _startPoint!,
        destination: _destinationPoint!,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) =>
              TouringDetailPage(touringId: id, groupId: widget.groupId),
        ),
        result: true,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _creation.touringId == null
              ? 'Touring belum berhasil dibuat. Periksa koneksi dan hak akses lalu coba lagi.'
              : 'Touring sudah dibuat, tetapi persiapan belum selesai tersimpan. Coba simpan lagi untuk melanjutkan touring yang sama.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _field(TextEditingController controller, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      enabled: !_loading,
      decoration: InputDecoration(labelText: label),
      validator: (v) =>
          v == null || v.trim().isEmpty ? '$label wajib diisi.' : null,
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_loading,
    child: Scaffold(
      appBar: AppBar(title: const Text('Buat Touring')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  'Langkah ${_step + 1} dari 3',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  const [
                    'Informasi perjalanan',
                    'Rute awal dan tujuan',
                    'Periksa dan buat',
                  ][_step],
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 20),
                if (_step == 0) ...[
                  _field(_name, 'Nama perjalanan'),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(
                      _date == null ? 'Pilih tanggal' : touringDate(_date!),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _quota,
                    enabled: !_loading,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Kuota peserta',
                    ),
                    validator: (v) => (int.tryParse(v ?? '') ?? 0) < 1
                        ? 'Kuota minimal 1 peserta.'
                        : null,
                  ),
                ],
                if (_step == 1) ...[
                  _field(_start, 'Nama titik awal'),
                  _field(_destination, 'Nama tujuan'),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _pickRoute,
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: Text(
                      _startPoint == null
                          ? 'Cari atau pilih awal dan tujuan'
                          : 'Ubah titik pada peta',
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_startPoint != null)
                    const Text('Titik awal dan tujuan sudah dipilih.'),
                  if (_route?.distanceMeters != null)
                    Text(
                      'Perkiraan rute: ${(_route!.distanceMeters! / 1000).toStringAsFixed(1)} km',
                    ),
                  const SizedBox(height: 10),
                  const Text(
                    'Checkpoint tambahan dapat ditambahkan dari Persiapan setelah touring dibuat.',
                  ),
                ],
                if (_step == 2) ...[
                  ListTile(
                    title: Text(_name.text),
                    subtitle: Text(
                      '${touringDate(_date!)} • Kuota ${_quota.text} peserta',
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.route),
                    title: Text('${_start.text} → ${_destination.text}'),
                    subtitle: const Text(
                      'Dua titik rute akan disimpan bersama touring.',
                    ),
                  ),
                  const Text(
                    'Setelah dibuat, Anda langsung masuk ke Persiapan untuk mengatur peserta, checkpoint tambahan, dan melihat kesiapan. Syarat serta persetujuan kesiapan tetap dikelola Panitia.',
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              if (_step > 0) ...[
                OutlinedButton(
                  onPressed: _loading || _creation.touringId != null
                      ? null
                      : () => setState(() {
                          _step--;
                          _error = null;
                        }),
                  child: const Text('Kembali'),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: _loading
                      ? null
                      : _step == 2
                      ? _create
                      : _next,
                  child: Text(
                    _step == 2
                        ? _creation.touringId == null
                              ? 'Buat & Buka Persiapan'
                              : 'Coba simpan lagi'
                        : 'Lanjut',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
